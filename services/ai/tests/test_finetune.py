import json
from pathlib import Path
import sys
from types import SimpleNamespace
from unittest.mock import MagicMock

import pytest

from app.ml.categorizer import STANDARD_CATEGORIES
from finetune.build_dataset import (
    build_curated_examples,
    build_dataset,
    export_mongo_examples,
    tx_to_chatml_example,
)
from finetune import train_qwen_lora


def _read_jsonl(path: Path) -> list[dict]:
    lines = [line for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    return [json.loads(line) for line in lines]


def test_build_dataset_outputs_valid_chatml_split(tmp_path: Path) -> None:
    summary = build_dataset(output_dir=tmp_path, val_ratio=0.1, seed=42)

    train_path = tmp_path / "train.jsonl"
    val_path = tmp_path / "val.jsonl"
    assert train_path.exists()
    assert val_path.exists()

    train_records = _read_jsonl(train_path)
    val_records = _read_jsonl(val_path)
    all_records = train_records + val_records

    assert summary["total"] == len(all_records)
    assert summary["train_count"] == len(train_records)
    assert summary["val_count"] == len(val_records)
    assert len(all_records) >= 50
    assert len(train_records) > len(val_records) >= 1

    for record in all_records:
        assert "messages" in record
        messages = record["messages"]
        assert isinstance(messages, list)
        assert [m["role"] for m in messages] == ["system", "user", "assistant"]
        for m in messages:
            assert isinstance(m["content"], str)
            assert m["content"].strip() != ""


def test_build_dataset_deterministic_seed(tmp_path: Path) -> None:
    dir_a = tmp_path / "a"
    dir_b = tmp_path / "b"
    build_dataset(output_dir=dir_a, val_ratio=0.1, seed=123)
    build_dataset(output_dir=dir_b, val_ratio=0.1, seed=123)

    assert (dir_a / "train.jsonl").read_text(encoding="utf-8") == (
        dir_b / "train.jsonl"
    ).read_text(encoding="utf-8")
    assert (dir_a / "val.jsonl").read_text(encoding="utf-8") == (
        dir_b / "val.jsonl"
    ).read_text(encoding="utf-8")


def test_curated_examples_cover_indian_upi_sms_and_grounded_qa() -> None:
    examples = build_curated_examples()
    assert len(examples) >= 60

    joined_users = "\n".join(ex["messages"][1]["content"] for ex in examples)
    joined_assistants = "\n".join(ex["messages"][2]["content"] for ex in examples)

    # Indian bank SMS coverage
    for bank in ("IOB:", "HDFC Bank:", "SBI:", "ICICI Bank"):
        assert bank in joined_users

    # Grounded Q&A citing exact transaction IDs & INR amounts
    assert "tx_oct_01" in joined_assistants
    assert "INR" in joined_assistants

    # Categorization examples produce valid JSON with standard categories
    cat_examples = [
        ex for ex in examples if "Respond strictly as JSON" in ex["messages"][0]["content"]
    ]
    assert len(cat_examples) >= 30
    for ex in cat_examples:
        parsed = json.loads(ex["messages"][2]["content"])
        assert parsed["category"] in STANDARD_CATEGORIES
        assert 0.0 <= parsed["confidence"] <= 1.0


def test_mongo_export_filters_completed_and_scrubs_pii(tmp_path: Path) -> None:
    docs = [
        {
            "userId": "user_123",
            "status": "completed",
            "merchantNormalized": "Swiggy",
            "merchantRaw": "SWIGGY 9876543210@ybl",
            "amount": 420.5,
            "direction": "debit",
            "rawMessage": (
                "IOB: A/c XXXXXX1252 debited Rs 420.50 via UPI Ref 123456789012 "
                "to 9876543210@ybl on Card XXXX4321."
            ),
            "category": "Food & Dining",
            "categoryConfidence": 0.96,
        }
    ]

    mock_collection = MagicMock()
    mock_collection.find.return_value = docs
    mock_db = MagicMock()
    mock_db.__getitem__.return_value = mock_collection
    mock_client = MagicMock()
    mock_client.get_default_database.return_value = mock_db

    exported = export_mongo_examples(
        mongo_uri="mongodb://localhost:27017/smart_track_ai",
        user_id="user_123",
        client=mock_client,
    )

    mock_collection.find.assert_called_once_with(
        {"userId": "user_123", "status": "completed"}
    )
    assert len(exported) == 1

    user_content = exported[0]["messages"][1]["content"]
    assert "XXXXXX1252" not in user_content
    assert "9876543210" not in user_content
    assert "123456789012" not in user_content
    assert "XXXX4321" not in user_content
    assert "[ACCOUNT]" in user_content
    assert "[PHONE]" in user_content
    assert "[REF]" in user_content
    assert "[CARD]" in user_content

    summary = build_dataset(
        output_dir=tmp_path,
        mongo_uri="mongodb://localhost:27017/smart_track_ai",
        user_id="user_123",
        mongo_client=mock_client,
    )
    assert summary["mongo_count"] == 1


def test_tx_to_chatml_example_normalizes_unknown_category() -> None:
    ex = tx_to_chatml_example(
        {
            "merchantNormalized": "Local Vendor",
            "merchantRaw": "LOCAL VENDOR",
            "amount": 100,
            "direction": "debit",
            "category": "NonExistentCategory",
        }
    )
    parsed = json.loads(ex["messages"][2]["content"])
    assert parsed["category"] == "Uncategorized"


def test_modelfile_and_readme_exist_with_expected_directives() -> None:
    finetune_dir = Path(__file__).resolve().parent.parent / "finetune"
    modelfile_path = finetune_dir / "Modelfile"
    readme_path = finetune_dir / "README.md"

    assert modelfile_path.exists()
    assert readme_path.exists()

    modelfile_text = modelfile_path.read_text(encoding="utf-8")
    assert "FROM qwen2.5:1.5b" in modelfile_text
    assert "PARAMETER temperature 0.2" in modelfile_text
    assert "PARAMETER num_ctx 4096" in modelfile_text
    assert "SYSTEM" in modelfile_text
    assert "INR" in modelfile_text

    readme_text = readme_path.read_text(encoding="utf-8")
    assert "ollama pull qwen2.5:3b" in readme_text
    assert "ollama create smart-track-qwen -f Modelfile" in readme_text
    assert "convert_hf_to_gguf.py" in readme_text


def test_train_qwen_lora_cuda_unavailable_error(monkeypatch: pytest.MonkeyPatch) -> None:
    fake_torch = SimpleNamespace(cuda=SimpleNamespace(is_available=lambda: False))
    monkeypatch.setitem(sys.modules, "torch", fake_torch)

    with pytest.raises(RuntimeError) as exc_info:
        train_qwen_lora.ensure_cuda_available()

    msg = str(exc_info.value)
    assert "CUDA GPU is not available" in msg
    assert "Colab" in msg
    assert "convert_hf_to_gguf.py" in msg
