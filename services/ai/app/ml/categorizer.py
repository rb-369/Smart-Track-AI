from datetime import datetime, timezone
import json
from pathlib import Path
import re
from typing import Any

import joblib
import numpy as np
from sklearn.feature_extraction.text import TfidfVectorizer
from sklearn.linear_model import LogisticRegression
from sklearn.model_selection import train_test_split
from sklearn.preprocessing import LabelEncoder
from xgboost import XGBClassifier

from app.config import Settings, get_settings
from app.llm.adapter import LLMAdapter

STANDARD_CATEGORIES: list[str] = [
    "Food & Dining",
    "Transport",
    "Utilities",
    "Shopping",
    "Subscriptions",
    "Healthcare",
    "Transfer",
    "Entertainment",
    "Income",
    "Uncategorized",
]

RULE_KEYWORDS: dict[str, list[str]] = {
    "Food & Dining": ["swiggy", "zomato", "blinkit", "zepto", "bigbasket", "chai", "cafe", "restaurant", "dmart"],
    "Transport": ["uber", "ola", "rapido", "irctc", "indian rai", "indian rail", "indian railways", "rail", "metro", "petrol", "fuel", "hpcl", "iocl", "bpcl", "fastag", "redbus", "makemytrip"],
    "Utilities": ["jio", "airtel", "vi", "electricity", "bescom", "kseb", "msedcl", "tneb", "tata power", "broadband", "wifi", "indane", "bharatgas"],
    "Shopping": ["amazon", "flipkart", "myntra", "ajio", "reliance", "nykaa", "meesho"],
    "Subscriptions": ["netflix", "spotify", "hotstar", "prime", "youtube"],
    "Entertainment": ["bookmyshow", "pvr", "inox", "cinema", "steam"],
    "Healthcare": ["pharmacy", "apollo", "practo", "hospital", "medplus", "1mg", "pharmeasy", "netmeds"],
    "Income": ["salary", "refund", "cashback"],
}

_MIN_LABELED_FOR_ML = 50
_ML_CONFIDENCE_THRESHOLD = 0.65

_COMPILED_RULES: list[tuple[str, re.Pattern[str]]] = [
    (
        category,
        re.compile(
            r"(?<![a-z0-9])(?:"
            + "|".join(re.escape(kw) for kw in keywords)
            + r")(?![a-z0-9])",
            re.IGNORECASE,
        ),
    )
    for category, keywords in RULE_KEYWORDS.items()
]


def _build_feature_text(tx: dict[str, Any]) -> str:
    """Combine merchant fields and direction into a normalized text feature."""
    merchant_norm = str(tx.get("merchantNormalized") or "").strip()
    merchant_raw = str(tx.get("merchantRaw") or "").strip()
    direction = str(tx.get("direction") or "debit").strip()
    return f"{merchant_norm} {merchant_raw} {direction}".strip().lower()


def _normalize_standard_category(raw_category: str | None) -> str:
    """Map an arbitrary string to one of STANDARD_CATEGORIES or Uncategorized."""
    if not raw_category:
        return "Uncategorized"
    cleaned = raw_category.strip().lower()
    for cat in STANDARD_CATEGORIES:
        if cat.lower() == cleaned:
            return cat
    return "Uncategorized"


class HybridCategorizer:
    """Three-stage hybrid transaction categorizer: Rules -> Personal ML -> LLM."""

    def __init__(
        self,
        models_dir: str | Path = "models",
        llm_adapter: LLMAdapter | None = None,
        settings: Settings | None = None,
    ) -> None:
        self.models_dir = Path(models_dir)
        self.settings = settings or get_settings()
        self.llm_adapter = llm_adapter or LLMAdapter(settings=self.settings)

    def _model_path(self, user_id: str) -> Path:
        safe_user_id = re.sub(r"[^a-zA-Z0-9_-]", "_", str(user_id))
        return self.models_dir / f"{safe_user_id}_cat.joblib"

    @staticmethod
    def match_rule(merchant_normalized: str, merchant_raw: str) -> str | None:
        """Stage 1: Match deterministic Indian UPI/merchant keyword rules."""
        text = f"{merchant_normalized or ''} {merchant_raw or ''}".strip()
        if not text:
            return None
        for category, pattern in _COMPILED_RULES:
            if pattern.search(text):
                return category
        return None

    def retrain(
        self,
        user_id: str,
        labeled_transactions: list[dict[str, Any]],
        current_version: int = 0,
    ) -> dict[str, Any]:
        """Train and persist a per-user TF-IDF + XGBoost/LogisticRegression model."""
        labeled = [
            tx
            for tx in labeled_transactions
            if tx.get("category") and str(tx.get("category")).strip() != "Uncategorized"
        ]
        labeled_count = len(labeled)
        if labeled_count < _MIN_LABELED_FOR_ML:
            return {
                "trained": False,
                "modelVersion": current_version,
                "accuracy": 0.0,
                "labeledCount": labeled_count,
            }

        texts = [_build_feature_text(tx) for tx in labeled]
        labels = [str(tx["category"]).strip() for tx in labeled]
        unique_classes = sorted(set(labels))
        if len(unique_classes) < 2:
            return {
                "trained": False,
                "modelVersion": current_version,
                "accuracy": 0.0,
                "labeledCount": labeled_count,
            }

        label_encoder = LabelEncoder()
        y = label_encoder.fit_transform(labels)

        vectorizer = TfidfVectorizer(ngram_range=(1, 2), max_features=2000)
        X = vectorizer.fit_transform(texts)

        class_counts = np.bincount(y)
        can_stratify = len(labeled) >= 10 and int(np.min(class_counts)) >= 2

        if can_stratify:
            X_train, X_val, y_train, y_val = train_test_split(
                X, y, test_size=0.2, random_state=42, stratify=y
            )
        else:
            X_train, X_val, y_train, y_val = X, X, y, y

        if len(set(y_train.tolist())) >= 2:
            classifier: Any = XGBClassifier(
                n_estimators=50,
                max_depth=4,
                learning_rate=0.1,
                eval_metric="mlogloss",
                random_state=42,
            )
        else:
            classifier = LogisticRegression(max_iter=500, random_state=42)

        classifier.fit(X_train, y_train)
        val_preds = classifier.predict(X_val)
        accuracy = float(np.mean(val_preds == y_val))

        # Refit on full labeled dataset before persisting
        if can_stratify:
            classifier.fit(X, y)

        self.models_dir.mkdir(parents=True, exist_ok=True)
        model_path = self._model_path(user_id)
        new_version = current_version + 1
        meta = {
            "userId": str(user_id),
            "labeledCount": labeled_count,
            "modelVersion": new_version,
            "modelPath": str(model_path),
            "accuracy": round(accuracy, 4),
            "lastTrainedAt": datetime.now(timezone.utc).isoformat(),
        }
        artifact = {
            "vectorizer": vectorizer,
            "classifier": classifier,
            "label_encoder": label_encoder,
            "meta": meta,
        }
        joblib.dump(artifact, model_path)

        return {
            "trained": True,
            "modelVersion": new_version,
            "accuracy": round(accuracy, 4),
            "labeledCount": labeled_count,
        }

    def _predict_personal_ml(
        self,
        user_id: str,
        merchant_raw: str,
        merchant_normalized: str,
        direction: str,
        labeled_history: list[dict[str, Any]] | None = None,
        ml_model_meta: dict[str, Any] | None = None,
    ) -> tuple[str, float] | None:
        """Stage 2: Load or train per-user model and return (category, confidence)."""
        model_path = self._model_path(user_id)
        if not model_path.exists() and labeled_history:
            current_ver = int((ml_model_meta or {}).get("modelVersion", 0))
            result = self.retrain(user_id, labeled_history, current_version=current_ver)
            if not result["trained"]:
                return None

        if not model_path.exists():
            return None

        artifact = joblib.load(model_path)
        vectorizer: TfidfVectorizer = artifact["vectorizer"]
        classifier: Any = artifact["classifier"]
        label_encoder: LabelEncoder = artifact["label_encoder"]

        text = _build_feature_text(
            {
                "merchantNormalized": merchant_normalized,
                "merchantRaw": merchant_raw,
                "direction": direction,
            }
        )
        X = vectorizer.transform([text])
        probs = classifier.predict_proba(X)[0]
        best_idx = int(np.argmax(probs))
        confidence = float(probs[best_idx])
        category = str(label_encoder.inverse_transform([best_idx])[0])
        return category, confidence

    async def _classify_with_llm(
        self,
        merchant_raw: str,
        merchant_normalized: str,
        amount: float,
        direction: str,
    ) -> tuple[str, float]:
        """Stage 3: Zero-shot LLM classification with graceful fallback."""
        provider, _, api_key, _ = self.settings.get_llm_credentials()
        if provider != "ollama" and not api_key:
            return "Uncategorized", 0.0

        system_prompt = (
            "You are a financial transaction categorizer. "
            f"Classify the transaction into exactly one of: {', '.join(STANDARD_CATEGORIES)}. "
            'Respond strictly as JSON: {"category": "<category>", "confidence": <0.0-1.0>}.'
        )
        user_prompt = (
            f"Merchant (normalized): {merchant_normalized}\n"
            f"Merchant (raw): {merchant_raw}\n"
            f"Amount: INR {amount}\n"
            f"Direction: {direction}"
        )

        try:
            raw_response = await self.llm_adapter.generate(
                system_prompt=system_prompt,
                user_prompt=user_prompt,
                json_mode=True,
            )
            parsed = json.loads(raw_response)
            category = _normalize_standard_category(parsed.get("category"))
            confidence = float(parsed.get("confidence", 0.7))
            confidence = max(0.0, min(1.0, confidence))
            return category, round(confidence, 4)
        except Exception:
            return "Uncategorized", 0.0

    async def categorize(
        self,
        user_id: str,
        merchant_raw: str,
        merchant_normalized: str,
        amount: float,
        direction: str,
        labeled_history: list[dict[str, Any]] | None = None,
        ml_model_meta: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        """Run 3-stage hybrid categorization and return category, source, and confidence."""
        rule_category = self.match_rule(merchant_normalized, merchant_raw)
        if rule_category is not None:
            return {
                "category": rule_category,
                "categorySource": "rule",
                "categoryConfidence": 0.98,
            }

        if direction.lower() == "credit":
            return {
                "category": "Income",
                "categorySource": "rule",
                "categoryConfidence": 0.88,
            }

        ml_prediction = self._predict_personal_ml(
            user_id=user_id,
            merchant_raw=merchant_raw,
            merchant_normalized=merchant_normalized,
            direction=direction,
            labeled_history=labeled_history,
            ml_model_meta=ml_model_meta,
        )
        if ml_prediction is not None:
            ml_category, ml_confidence = ml_prediction
            if ml_confidence >= _ML_CONFIDENCE_THRESHOLD:
                return {
                    "category": ml_category,
                    "categorySource": "ml",
                    "categoryConfidence": round(ml_confidence, 4),
                }

        llm_category, llm_confidence = await self._classify_with_llm(
            merchant_raw=merchant_raw,
            merchant_normalized=merchant_normalized,
            amount=amount,
            direction=direction,
        )
        return {
            "category": llm_category,
            "categorySource": "llm",
            "categoryConfidence": llm_confidence,
        }
