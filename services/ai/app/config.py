from typing import Literal

from pydantic_settings import BaseSettings, SettingsConfigDict

LLMProvider = Literal["local", "ollama", "gemini", "nvidia", "openrouter", "openai"]


class Settings(BaseSettings):
    """Application settings loaded from environment variables."""

    model_config = SettingsConfigDict(
        env_file=(".env", "../../.env"),
        env_file_encoding="utf-8",
        extra="ignore",
    )

    MONGO_URI: str = "mongodb://localhost:27017/smart_track_ai"
    QDRANT_URL: str = "http://localhost:6333"
    INTERNAL_API_SECRET: str = ""

    LLM_PROVIDER: LLMProvider = "local"
    LOCAL_LLM_MODEL: str = "smart-track-qwen"
    LOCAL_LLM_BASE_URL: str = "http://localhost:11434"
    GEMINI_API_KEY: str = ""
    GEMINI_MODEL: str = "gemini-2.5-flash"
    GEMINI_BASE_URL: str = "https://generativelanguage.googleapis.com/v1beta"
    NVIDIA_API_KEY: str = ""
    NVIDIA_MODEL: str = "meta/llama-3.1-70b-instruct"
    NVIDIA_BASE_URL: str = "https://integrate.api.nvidia.com/v1"
    OPENROUTER_API_KEY: str = ""
    OPENROUTER_MODEL: str = "qwen/qwen-2.5-72b-instruct"
    OPENROUTER_BASE_URL: str = "https://openrouter.ai/api/v1"
    OPENAI_API_KEY: str = ""
    OPENAI_MODEL: str = "gpt-4o-mini"
    OPENAI_BASE_URL: str = "https://api.openai.com/v1"

    EMBEDDING_MODEL: str = "sentence-transformers/all-MiniLM-L6-v2"

    def get_llm_credentials(self) -> tuple[str, str, str, str]:
        """Return (normalized_provider, model, api_key, base_url) for active provider."""
        raw_provider = (self.LLM_PROVIDER or "local").lower()
        normalized = "ollama" if raw_provider == "local" else raw_provider

        provider_map: dict[str, tuple[str, str, str]] = {
            "ollama": (self.LOCAL_LLM_MODEL, "", self.LOCAL_LLM_BASE_URL),
            "gemini": (self.GEMINI_MODEL, self.GEMINI_API_KEY, self.GEMINI_BASE_URL),
            "nvidia": (self.NVIDIA_MODEL, self.NVIDIA_API_KEY, self.NVIDIA_BASE_URL),
            "openrouter": (
                self.OPENROUTER_MODEL,
                self.OPENROUTER_API_KEY,
                self.OPENROUTER_BASE_URL,
            ),
            "openai": (self.OPENAI_MODEL, self.OPENAI_API_KEY, self.OPENAI_BASE_URL),
        }

        if normalized not in provider_map:
            raise ValueError(f"Unsupported LLM provider: {self.LLM_PROVIDER}")

        model, api_key, base_url = provider_map[normalized]
        return normalized, model, api_key, base_url


settings = Settings()


def get_settings() -> Settings:
    """Return a fresh Settings instance (supports env overrides in tests)."""
    return Settings()
