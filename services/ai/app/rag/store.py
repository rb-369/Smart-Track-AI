from datetime import datetime, timezone
import uuid
from typing import Any

from qdrant_client import QdrantClient
from qdrant_client.models import (
    Distance,
    FieldCondition,
    Filter,
    MatchValue,
    PointStruct,
    VectorParams,
)

from app.config import Settings, get_settings


class QdrantRAGStore:
    """Qdrant vector store for user-scoped transaction RAG."""

    COLLECTION_NAME = "transactions_rag"
    VECTOR_SIZE = 384

    def __init__(
        self,
        client: QdrantClient | None = None,
        embedder: Any = None,
        settings: Settings | None = None,
    ) -> None:
        self.settings = settings or get_settings()
        self._client = client
        self._embedder = embedder

    @property
    def client(self) -> QdrantClient:
        if self._client is None:
            self._client = QdrantClient(url=self.settings.QDRANT_URL)
        return self._client

    def _get_embedder(self) -> Any:
        if self._embedder is None:
            from sentence_transformers import SentenceTransformer

            self._embedder = SentenceTransformer(self.settings.EMBEDDING_MODEL)
        return self._embedder

    def _embed(self, text: str) -> list[float]:
        vector = self._get_embedder().encode(text)
        if hasattr(vector, "tolist"):
            return vector.tolist()
        return list(vector)

    @staticmethod
    def point_id_for(transaction_id: str) -> str:
        """Generate a deterministic UUID5 point ID from a transaction ID."""
        return str(uuid.uuid5(uuid.NAMESPACE_DNS, str(transaction_id)))

    def ensure_collection(self) -> None:
        """Create the transactions_rag collection if it does not already exist."""
        if not self.client.collection_exists(self.COLLECTION_NAME):
            self.client.create_collection(
                collection_name=self.COLLECTION_NAME,
                vectors_config=VectorParams(
                    size=self.VECTOR_SIZE,
                    distance=Distance.COSINE,
                ),
            )

    @staticmethod
    def _parse_occurred_at(occurred_at: Any) -> tuple[str, int]:
        if isinstance(occurred_at, datetime):
            dt = (
                occurred_at
                if occurred_at.tzinfo is not None
                else occurred_at.replace(tzinfo=timezone.utc)
            )
            return dt.isoformat(), int(dt.timestamp())
        if isinstance(occurred_at, (int, float)):
            ts = int(occurred_at)
            dt = datetime.fromtimestamp(ts, tz=timezone.utc)
            return dt.isoformat(), ts
        if isinstance(occurred_at, str) and occurred_at.strip():
            raw = occurred_at.strip()
            try:
                normalized = raw.replace("Z", "+00:00")
                dt = datetime.fromisoformat(normalized)
                if dt.tzinfo is None:
                    dt = dt.replace(tzinfo=timezone.utc)
                return raw, int(dt.timestamp())
            except ValueError:
                return raw, 0
        return "", 0

    @classmethod
    def build_text_summary(cls, transaction_dict: dict[str, Any]) -> tuple[str, int]:
        """Build the canonical text summary and epoch timestamp for a transaction."""
        direction = transaction_dict.get("direction", "debit")
        amount = transaction_dict.get("amount", 0)
        merchant_normalized = (
            transaction_dict.get("merchantNormalized")
            or transaction_dict.get("merchantRaw")
            or "Unknown"
        )
        occurred_at_str, occurred_at_ts = cls._parse_occurred_at(
            transaction_dict.get("occurredAt")
        )
        category = transaction_dict.get("category", "Uncategorized")

        user_context = transaction_dict.get("userContext")
        if isinstance(user_context, dict):
            note = user_context.get("note", "") or ""
            tags_raw = user_context.get("tags", [])
        else:
            note = transaction_dict.get("note", "") or ""
            tags_raw = transaction_dict.get("tags", [])

        if isinstance(tags_raw, (list, tuple)):
            tags = ", ".join(str(tag) for tag in tags_raw)
        else:
            tags = str(tags_raw or "")

        summary = (
            f"{direction} of INR {amount} at {merchant_normalized} on {occurred_at_str} "
            f"in category {category}. Context: {note} Tags: {tags}"
        )
        return summary, occurred_at_ts

    def upsert_transaction(
        self,
        user_id: str,
        transaction_dict: dict[str, Any],
    ) -> str:
        """Embed and upsert a transaction into Qdrant scoped by userId."""
        if not user_id:
            raise ValueError("user_id is required for upsert_transaction")

        transaction_id = str(
            transaction_dict.get("transactionId")
            or transaction_dict.get("_id")
            or transaction_dict.get("id")
            or ""
        )
        if not transaction_id:
            raise ValueError("transaction_dict must include _id or transactionId")

        text_summary, occurred_at_ts = self.build_text_summary(transaction_dict)
        vector = self._embed(text_summary)
        point_id = self.point_id_for(transaction_id)

        merchant_normalized = (
            transaction_dict.get("merchantNormalized")
            or transaction_dict.get("merchantRaw")
            or "Unknown"
        )
        payload = {
            "userId": str(user_id),
            "transactionId": transaction_id,
            "direction": transaction_dict.get("direction", "debit"),
            "amount": float(transaction_dict.get("amount", 0)),
            "category": transaction_dict.get("category", "Uncategorized"),
            "merchantNormalized": merchant_normalized,
            "occurredAtTs": occurred_at_ts,
            "status": transaction_dict.get("status", "needs_context"),
            "textSummary": text_summary,
        }

        self.client.upsert(
            collection_name=self.COLLECTION_NAME,
            points=[
                PointStruct(
                    id=point_id,
                    vector=vector,
                    payload=payload,
                )
            ],
        )
        return point_id

    def search(
        self,
        user_id: str,
        query: str,
        limit: int = 8,
    ) -> list[dict[str, Any]]:
        """Search transactions in Qdrant with mandatory userId isolation filter."""
        if not user_id:
            raise ValueError("user_id is required for RAG search")

        query_vector = self._embed(query)
        user_filter = Filter(
            must=[
                FieldCondition(
                    key="userId",
                    match=MatchValue(value=str(user_id)),
                )
            ]
        )

        if hasattr(self.client, "query_points"):
            response = self.client.query_points(
                collection_name=self.COLLECTION_NAME,
                query=query_vector,
                query_filter=user_filter,
                limit=limit,
            )
            points = response.points
        else:
            points = self.client.search(
                collection_name=self.COLLECTION_NAME,
                query_vector=query_vector,
                query_filter=user_filter,
                limit=limit,
            )

        results: list[dict[str, Any]] = []
        for point in points:
            item = dict(point.payload or {})
            item["id"] = str(point.id)
            item["score"] = float(point.score)
            results.append(item)
        return results
