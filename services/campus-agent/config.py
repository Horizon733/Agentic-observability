"""Settings, the LLM model, and the one-line error logger every module uses."""
import contextvars
import logging
import os
import time

import litellm
from google.adk.models.lite_llm import LiteLlm
from telemetry import trace_id

LLM_PROVIDER = os.getenv("LLM_PROVIDER", "groq").lower()      # groq | gemini | openai | anthropic | ...
LLM_MODEL = os.getenv("LLM_MODEL", "openai/gpt-oss-120b")
LLM_API_KEY = os.getenv("LLM_API_KEY", "")
QDRANT_URL = os.getenv("QDRANT_URL", "http://qdrant.campus:6333")
TOOLS_MCP_URL = os.getenv("TOOLS_MCP_URL", "http://campus-tools-mcp.campus:8001/mcp")
SESSION_DB_URL = os.getenv("SESSION_DB_URL", "sqlite+aiosqlite:////data/sessions.db")
FAQ_COLLECTION, EPISODE_COLLECTION = "pdu_faqs", "episodes"

# --- logging: one greppable line per error, no stack-trace spam ---------------
logging.basicConfig(level=logging.WARNING, format="%(levelname)s %(message)s")
for noisy in ("LiteLLM", "litellm", "httpx", "httpcore", "google_adk", "google_genai", "mcp", "uvicorn.access"):
    logging.getLogger(noisy).setLevel(logging.CRITICAL)
litellm.suppress_debug_info = True
log = logging.getLogger("campus-agent")
log.setLevel(logging.INFO)

# Friendly messages for the current /chat request (shown in the chat window).
request_errors: contextvars.ContextVar[list] = contextvars.ContextVar("request_errors", default=None)


_last_logged: dict[str, float] = {}


def report_error(code: str, friendly: str, **fields) -> None:
    """Log `ERROR code=X key=value ... detail="..."` and remember a friendly message.
    The same code+dependency is logged at most once every 15 s so health polling can't flood the logs."""
    detail = str(fields.pop("detail", "")).replace('"', "'").replace("\n", " ")[:200]
    pairs = " ".join(f"{k}={v}" for k, v in fields.items())
    key = f"{code}:{fields.get('dependency', '')}"
    if time.time() - _last_logged.get(key, 0) > 15:
        _last_logged[key] = time.time()
        # ONE structured line: code=X dependency=... target=... trace_id=... detail="..." (machines read this)
        log.error('code=%s %s trace_id=%s detail="%s"', code, pairs, trace_id(), detail)
    errors = request_errors.get()
    if friendly and errors is not None and friendly not in errors:
        errors.append(friendly)


# --- the LLM -----------------------------------------------------------------
def litellm_model() -> str:
    """LiteLLM model string, e.g. 'groq/openai/gpt-oss-120b' or 'gemini/gemini-2.5-flash'."""
    return f"{LLM_PROVIDER}/{LLM_MODEL}"


def llm_kwargs() -> dict:
    """Extra LiteLLM settings. Reasoning models (e.g. gpt-oss) spend 'thinking' tokens that
    count against free-tier tokens-per-minute limits; LLM_REASONING_EFFORT=low keeps them small."""
    effort = os.getenv("LLM_REASONING_EFFORT", "")
    return {"reasoning_effort": effort} if effort else {}


def adk_model():
    """Gemini is used natively by ADK; every other provider goes through LiteLlm."""
    if LLM_PROVIDER == "gemini":
        os.environ["GOOGLE_API_KEY"] = LLM_API_KEY
        return LLM_MODEL
    return LiteLlm(model=litellm_model(), api_key=LLM_API_KEY, **llm_kwargs())


async def llm_text(prompt: str) -> str:
    """One plain LLM call (used to summarise sessions into episodic memory)."""
    resp = await litellm.acompletion(model=litellm_model(), api_key=LLM_API_KEY, **llm_kwargs(),
                                     messages=[{"role": "user", "content": prompt}])
    return resp.choices[0].message.content.strip()
