from typing import Any

import httpx

from app.config import Settings, get_settings
from app.llm.scrubber import scrub_pii

_OPENAI_COMPAT_DEFAULT_URLS: dict[str, str] = {
    "openai": "https://api.openai.com/v1",
    "openrouter": "https://openrouter.ai/api/v1",
    "nvidia": "https://integrate.api.nvidia.com/v1",
}
_GEMINI_DEFAULT_URL = "https://generativelanguage.googleapis.com/v1beta"
_OLLAMA_DEFAULT_URL = "http://localhost:11434"


class LLMAdapter:
    """Configurable async LLM adapter with automatic PII scrubbing."""

    def __init__(
        self,
        settings: Settings | None = None,
        scrub_ollama: bool = True,
        timeout: float = 30.0,
    ) -> None:
        self.settings = settings or get_settings()
        self.scrub_ollama = scrub_ollama
        self.timeout = timeout

    async def generate(
        self,
        system_prompt: str,
        user_prompt: str,
        json_mode: bool = False,
    ) -> str:
        """Generate a completion from the configured LLM provider."""
        provider = self.settings.LLM_PROVIDER.lower()
        should_scrub = provider != "ollama" or self.scrub_ollama
        prompt_to_send = scrub_pii(user_prompt) if should_scrub else user_prompt

        async with httpx.AsyncClient(timeout=self.timeout) as client:
            if provider == "gemini":
                return await self._generate_gemini(
                    client, system_prompt, prompt_to_send, json_mode
                )
            if provider in _OPENAI_COMPAT_DEFAULT_URLS:
                return await self._generate_openai_compat(
                    client, provider, system_prompt, prompt_to_send, json_mode
                )
            if provider == "ollama":
                return await self._generate_ollama(
                    client, system_prompt, prompt_to_send, json_mode
                )

        raise ValueError(f"Unsupported LLM provider: {self.settings.LLM_PROVIDER}")

    async def _generate_gemini(
        self,
        client: httpx.AsyncClient,
        system_prompt: str,
        user_prompt: str,
        json_mode: bool,
    ) -> str:
        base_url = (self.settings.LLM_BASE_URL or _GEMINI_DEFAULT_URL).rstrip("/")
        url = f"{base_url}/models/{self.settings.LLM_MODEL}:generateContent"
        payload: dict[str, Any] = {
            "system_instruction": {"parts": [{"text": system_prompt}]},
            "contents": [{"role": "user", "parts": [{"text": user_prompt}]}],
        }
        if json_mode:
            payload["generationConfig"] = {"responseMimeType": "application/json"}

        response = await client.post(
            url,
            params={"key": self.settings.LLM_API_KEY},
            json=payload,
        )
        response.raise_for_status()
        data = response.json()
        return data["candidates"][0]["content"]["parts"][0]["text"]

    async def _generate_openai_compat(
        self,
        client: httpx.AsyncClient,
        provider: str,
        system_prompt: str,
        user_prompt: str,
        json_mode: bool,
    ) -> str:
        default_url = _OPENAI_COMPAT_DEFAULT_URLS[provider]
        base_url = (self.settings.LLM_BASE_URL or default_url).rstrip("/")
        url = f"{base_url}/chat/completions"
        headers = {
            "Authorization": f"Bearer {self.settings.LLM_API_KEY}",
            "Content-Type": "application/json",
        }
        payload: dict[str, Any] = {
            "model": self.settings.LLM_MODEL,
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt},
            ],
        }
        if json_mode:
            payload["response_format"] = {"type": "json_object"}

        response = await client.post(url, headers=headers, json=payload)
        response.raise_for_status()
        data = response.json()
        return data["choices"][0]["message"]["content"]

    async def _generate_ollama(
        self,
        client: httpx.AsyncClient,
        system_prompt: str,
        user_prompt: str,
        json_mode: bool,
    ) -> str:
        base_url = (self.settings.LLM_BASE_URL or _OLLAMA_DEFAULT_URL).rstrip("/")
        url = f"{base_url}/api/chat"
        payload: dict[str, Any] = {
            "model": self.settings.LLM_MODEL,
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt},
            ],
            "stream": False,
        }
        if json_mode:
            payload["format"] = "json"

        response = await client.post(url, json=payload)
        response.raise_for_status()
        data = response.json()
        return data["message"]["content"]
