from collections.abc import Awaitable, Callable
import json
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
        timeout: float = 240.0,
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
        provider, model, api_key, base_url = self.settings.get_llm_credentials()
        should_scrub = provider != "ollama" or self.scrub_ollama
        prompt_to_send = scrub_pii(user_prompt) if should_scrub else user_prompt

        async with httpx.AsyncClient(timeout=self.timeout) as client:
            if provider == "gemini":
                return await self._generate_gemini(
                    client,
                    model,
                    api_key,
                    base_url,
                    system_prompt,
                    prompt_to_send,
                    json_mode,
                )
            if provider in _OPENAI_COMPAT_DEFAULT_URLS:
                return await self._generate_openai_compat(
                    client,
                    provider,
                    model,
                    api_key,
                    base_url,
                    system_prompt,
                    prompt_to_send,
                    json_mode,
                )
            if provider == "ollama":
                return await self._generate_ollama(
                    client,
                    model,
                    base_url,
                    system_prompt,
                    prompt_to_send,
                    json_mode,
                )

        raise ValueError(f"Unsupported LLM provider: {self.settings.LLM_PROVIDER}")

    async def _generate_gemini(
        self,
        client: httpx.AsyncClient,
        model: str,
        api_key: str,
        base_url: str,
        system_prompt: str,
        user_prompt: str,
        json_mode: bool,
    ) -> str:
        resolved_base = (base_url or _GEMINI_DEFAULT_URL).rstrip("/")
        url = f"{resolved_base}/models/{model}:generateContent"
        payload: dict[str, Any] = {
            "system_instruction": {"parts": [{"text": system_prompt}]},
            "contents": [{"role": "user", "parts": [{"text": user_prompt}]}],
        }
        if json_mode:
            payload["generationConfig"] = {"responseMimeType": "application/json"}

        response = await client.post(
            url,
            params={"key": api_key},
            json=payload,
        )
        response.raise_for_status()
        data = response.json()
        return data["candidates"][0]["content"]["parts"][0]["text"]

    async def _generate_openai_compat(
        self,
        client: httpx.AsyncClient,
        provider: str,
        model: str,
        api_key: str,
        base_url: str,
        system_prompt: str,
        user_prompt: str,
        json_mode: bool,
    ) -> str:
        default_url = _OPENAI_COMPAT_DEFAULT_URLS[provider]
        resolved_base = (base_url or default_url).rstrip("/")
        url = f"{resolved_base}/chat/completions"
        headers = {
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/json",
        }
        payload: dict[str, Any] = {
            "model": model,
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
        model: str,
        base_url: str,
        system_prompt: str,
        user_prompt: str,
        json_mode: bool,
    ) -> str:
        resolved_base = (base_url or _OLLAMA_DEFAULT_URL).rstrip("/")
        url = f"{resolved_base}/api/chat"
        payload: dict[str, Any] = {
            "model": model,
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt},
            ],
            "stream": False,
            "options": {"num_predict": 240, "num_ctx": 2048},
        }
        if json_mode:
            payload["format"] = "json"

        response = await client.post(url, json=payload)
        response.raise_for_status()
        data = response.json()
        return data["message"]["content"]

    async def generate_with_tools(
        self,
        system_prompt: str,
        user_prompt: str,
        tools: list[dict[str, Any]],
        tool_executor: Callable[[str, dict[str, Any]], Awaitable[dict[str, Any]]],
        max_steps: int = 4,
    ) -> str:
        """Run a multi-turn tool-calling loop with graceful fallback."""
        provider, model, api_key, base_url = self.settings.get_llm_credentials()
        should_scrub = provider != "ollama" or self.scrub_ollama
        prompt_to_send = scrub_pii(user_prompt) if should_scrub else user_prompt

        async with httpx.AsyncClient(timeout=self.timeout) as client:
            if provider == "gemini":
                return await self._tool_loop_gemini(
                    client, model, api_key, base_url, system_prompt, prompt_to_send, tools, tool_executor, max_steps
                )
            if provider in _OPENAI_COMPAT_DEFAULT_URLS:
                return await self._tool_loop_openai_compat(
                    client, provider, model, api_key, base_url, system_prompt, prompt_to_send, tools, tool_executor, max_steps
                )
            if provider == "ollama":
                return await self._tool_loop_ollama(
                    client, model, base_url, system_prompt, prompt_to_send, tools, tool_executor, max_steps
                )

        raise ValueError(f"Unsupported LLM provider: {self.settings.LLM_PROVIDER}")

    async def _tool_loop_openai_compat(
        self,
        client: httpx.AsyncClient,
        provider: str,
        model: str,
        api_key: str,
        base_url: str,
        system_prompt: str,
        user_prompt: str,
        tools: list[dict[str, Any]],
        tool_executor: Callable[[str, dict[str, Any]], Awaitable[dict[str, Any]]],
        max_steps: int,
    ) -> str:
        resolved_base = (base_url or _OPENAI_COMPAT_DEFAULT_URLS[provider]).rstrip("/")
        url = f"{resolved_base}/chat/completions"
        headers = {
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/json",
        }
        messages: list[dict[str, Any]] = [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ]
        for _ in range(max_steps):
            response = await client.post(
                url,
                headers=headers,
                json={"model": model, "messages": messages, "tools": tools},
            )
            response.raise_for_status()
            msg = response.json()["choices"][0]["message"]
            tool_calls = msg.get("tool_calls") or []
            if not tool_calls:
                return msg.get("content") or ""
            messages.append(msg)
            for tc in tool_calls:
                fn = tc.get("function") or {}
                name = str(fn.get("name") or "")
                raw_args = fn.get("arguments") or "{}"
                args = json.loads(raw_args) if isinstance(raw_args, str) else dict(raw_args)
                result = await tool_executor(name, args)
                messages.append(
                    {
                        "role": "tool",
                        "tool_call_id": tc.get("id", name),
                        "content": json.dumps(result, default=str),
                    }
                )
        return await self._generate_openai_compat(
            client, provider, model, api_key, base_url, system_prompt, user_prompt, False
        )

    async def _tool_loop_gemini(
        self,
        client: httpx.AsyncClient,
        model: str,
        api_key: str,
        base_url: str,
        system_prompt: str,
        user_prompt: str,
        tools: list[dict[str, Any]],
        tool_executor: Callable[[str, dict[str, Any]], Awaitable[dict[str, Any]]],
        max_steps: int,
    ) -> str:
        resolved_base = (base_url or _GEMINI_DEFAULT_URL).rstrip("/")
        url = f"{resolved_base}/models/{model}:generateContent"
        declarations = [
            {
                "name": t["function"]["name"],
                "description": t["function"]["description"],
                "parameters": t["function"]["parameters"],
            }
            for t in tools
            if "function" in t
        ]
        contents: list[dict[str, Any]] = [
            {"role": "user", "parts": [{"text": user_prompt}]}
        ]
        for _ in range(max_steps):
            response = await client.post(
                url,
                params={"key": api_key},
                json={
                    "system_instruction": {"parts": [{"text": system_prompt}]},
                    "contents": contents,
                    "tools": [{"functionDeclarations": declarations}],
                },
            )
            response.raise_for_status()
            candidate = response.json()["candidates"][0]["content"]
            parts = candidate.get("parts") or []
            fn_calls = [p["functionCall"] for p in parts if "functionCall" in p]
            if not fn_calls:
                texts = [p["text"] for p in parts if "text" in p]
                return "\n".join(texts).strip()
            contents.append({"role": "model", "parts": parts})
            resp_parts = []
            for fc in fn_calls:
                name = str(fc.get("name") or "")
                args = dict(fc.get("args") or {})
                result = await tool_executor(name, args)
                resp_parts.append(
                    {"functionResponse": {"name": name, "response": result}}
                )
            contents.append({"role": "user", "parts": resp_parts})
        return await self._generate_gemini(
            client, model, api_key, base_url, system_prompt, user_prompt, False
        )

    async def _tool_loop_ollama(
        self,
        client: httpx.AsyncClient,
        model: str,
        base_url: str,
        system_prompt: str,
        user_prompt: str,
        tools: list[dict[str, Any]],
        tool_executor: Callable[[str, dict[str, Any]], Awaitable[dict[str, Any]]],
        max_steps: int,
    ) -> str:
        resolved_base = (base_url or _OLLAMA_DEFAULT_URL).rstrip("/")
        url = f"{resolved_base}/api/chat"
        messages: list[dict[str, Any]] = [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ]
        try:
            for _ in range(max_steps):
                response = await client.post(
                    url,
                    json={
                        "model": model,
                        "messages": messages,
                        "tools": tools,
                        "stream": False,
                    },
                )
                if response.status_code == 400:
                    break
                response.raise_for_status()
                msg = response.json().get("message") or {}
                tool_calls = msg.get("tool_calls") or []
                if not tool_calls:
                    return str(msg.get("content") or "")
                messages.append(msg)
                for tc in tool_calls:
                    fn = tc.get("function") or {}
                    name = str(fn.get("name") or "")
                    raw_args = fn.get("arguments") or {}
                    args = json.loads(raw_args) if isinstance(raw_args, str) else dict(raw_args)
                    result = await tool_executor(name, args)
                    messages.append(
                        {"role": "tool", "content": json.dumps(result, default=str)}
                    )
        except httpx.HTTPStatusError:
            pass
        return await self._generate_ollama(
            client, model, base_url, system_prompt, user_prompt, False
        )
