from typing import Literal

from pydantic_settings import BaseSettings, SettingsConfigDict

LLMProvider = Literal["gemini", "nvidia", "openrouter", "ollama", "openai"]


class Settings(BaseSettings):
    """Application settings loaded from environment variables."""

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    MONGO_URI: str = "mongodb://localhost:27017/smart_track_ai"
    QDRANT_URL: str = "http://localhost:6333"
    INTERNAL_API_SECRET: str = ""

    LLM_PROVIDER: LLMProvider = "gemini"
    LLM_MODEL: str = "gemini-2.0-flash"
    LLM_API_KEY: str = ""
    LLM_BASE_URL: str | None = None

    EMBEDDING_MODEL: str = "sentence-transformers/all-MiniLM-L6-v2"


settings = Settings()


def get_settings() -> Settings:
    """Return a fresh Settings instance (supports env overrides in tests)."""
    return Settings()
