"""FastAPI front door for campus_agent: chat API, health checks and the web UI."""
import asyncio
import time
from contextlib import asynccontextmanager
from pathlib import Path

import httpx
from fastapi import FastAPI
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from google.adk.agents.run_config import RunConfig
from google.genai import types
from pydantic import BaseModel
from qdrant_client.http.exceptions import UnexpectedResponse

import telemetry

telemetry.setup("campus-agent")   # first: ADK picks up the tracer and meter providers it sets

from agent import memory_service, runner, session_service  # noqa: E402
from config import (FAQ_COLLECTION, LLM_API_KEY, LLM_MODEL, LLM_PROVIDER, TOOLS_MCP_URL, log,
                    report_error, request_errors)
from guards import MAX_LLM_CALLS, check_user_message
from rag import QDRANT_TARGET, qdrant

APP = "campus"
AUTO_SAVE_AFTER_TURNS = 10
STUDENTS = {
    "aarav": {"name": "Aarav", "profile": "B.Tech Computer Engineering (final year), 72%, general category, plans to take GATE"},
    "diya": {"name": "Diya", "profile": "B.Sc Physics, 68%, SC category, interested in data science"},
    "kabir": {"name": "Kabir", "profile": "B.Com, 81%, 2 years work experience, took CAT"},
}

@asynccontextmanager
async def lifespan(_app):
    try:
        memory_service.ensure_collection()
    except Exception:
        pass  # the health check below logs the real error
    log.info("startup provider=%s model=%s tools=%s qdrant=%s", LLM_PROVIDER, LLM_MODEL, TOOLS_MCP_URL, QDRANT_TARGET)
    await healthz()  # logs an ERROR line for every broken dependency right at startup
    yield


app = FastAPI(title="campus-agent", lifespan=lifespan)
STATIC = Path(__file__).parent / "static"
app.mount("/static", StaticFiles(directory=STATIC), name="static")


class ChatIn(BaseModel):
    student_id: str
    session_id: str
    message: str


class SessionIn(BaseModel):
    student_id: str
    session_id: str


@app.get("/")
def index():
    return FileResponse(STATIC / "index.html")


@app.get("/students")
def students():
    return STUDENTS


async def get_or_create_session(student_id: str, session_id: str):
    session = await session_service.get_session(app_name=APP, user_id=student_id, session_id=session_id)
    if session is None:
        s = STUDENTS.get(student_id, {"name": student_id, "profile": "unknown"})
        # Session state = working memory the instruction template and tools can read.
        session = await session_service.create_session(
            app_name=APP, user_id=student_id, session_id=session_id,
            state={"student_name": s["name"], "student_profile": s["profile"]})
    return session


def llm_error(e: Exception) -> None:
    text = f"{type(e).__name__}: {e}"
    if "AuthenticationError" in text or "401" in text or "API key" in text or "API_KEY_INVALID" in text:
        report_error("LLM_AUTH_FAILED", "My language model rejected our API key, so I can't answer right now.",
                     dependency="llm", provider=LLM_PROVIDER, detail=text)
    elif "LlmCallsLimitExceeded" in text:
        report_error("AGENT_LOOP", "I repeated the same lookup too many times, so I stopped searching early.",
                     dependency="campus-agent", limit=MAX_LLM_CALLS, detail=text)
    elif "RateLimit" in text or "429" in text:
        report_error("LLM_RATE_LIMITED", "The language model is rate-limiting us. Please try again in a minute.",
                     dependency="llm", provider=LLM_PROVIDER, detail=text)
    else:
        report_error("LLM_ERROR", "Something went wrong while I was thinking. Please try again.",
                     dependency="llm", provider=LLM_PROVIDER, detail=text)


@app.post("/chat")
async def chat(body: ChatIn):
    # One root span per question: every ADK span (LLM calls, tools) and the MCP server's spans nest under it.
    with telemetry.tracer.start_as_current_span("chat", attributes={"student.id": body.student_id,
                                                                   "session.id": body.session_id}) as span:
        reply = await answer_chat(body)
        span.set_attribute("campus.tokens", reply["tokens"])
        span.set_attribute("campus.errors", len(reply["errors"]))
        return reply


async def answer_chat(body: ChatIn):
    started = time.time()
    request_errors.set([])
    await get_or_create_session(body.student_id, body.session_id)

    check_user_message(body.student_id, body.message)   # logs a direct prompt-injection attempt

    answer, calls, responses, tokens = "", {}, {}, 0
    try:
        message = types.Content(role="user", parts=[types.Part(text=body.message)])
        async for event in runner.run_async(user_id=body.student_id, session_id=body.session_id, new_message=message,
                                            run_config=RunConfig(max_llm_calls=MAX_LLM_CALLS)):
            if event.usage_metadata and event.usage_metadata.total_token_count:
                tokens += event.usage_metadata.total_token_count   # LLM tokens used (rate limits!)
            for fc in event.get_function_calls():
                calls[fc.id] = {"name": fc.name, "input": dict(fc.args or {})}
            for fr in event.get_function_responses():
                responses[fr.id] = fr.response
            if event.is_final_response() and event.content and event.content.parts:
                answer = "".join(p.text or "" for p in event.content.parts if not p.thought)
    except Exception as e:
        llm_error(e)

    tool_calls = [{**c, "output": responses.get(i)} for i, c in calls.items()]
    sources = [r for t in tool_calls if t["name"] == "search_faqs"
               for r in (t["output"] or {}).get("results", [])]

    # Working memory: the latest turns stored in the ADK session.
    session = await session_service.get_session(app_name=APP, user_id=body.student_id, session_id=body.session_id)
    turns = [{"role": e.author, "text": p.text} for e in session.events if e.content and e.content.parts
             for p in e.content.parts if p.text and not p.thought]
    # Episodic memory: the same search PreloadMemoryTool ran, repeated here for the debug panel.
    recalled = await memory_service.search_memory(app_name=APP, user_id=body.student_id, query=body.message)
    user_turns = sum(1 for t in turns if t["role"] == "user")
    if user_turns == AUTO_SAVE_AFTER_TURNS:
        asyncio.create_task(memory_service.add_session_to_memory(session))

    errors = request_errors.get()
    names = [t["name"] for t in tool_calls]
    route = ("eligibility" if "match_eligibility" in names else "web" if "web_search" in names
             else "faq" if "search_faqs" in names else "error" if errors else "direct")
    log.info("chat student=%s session=%s route=%s tools=%s errors=%d tokens=%d latency_ms=%d trace_id=%s",
             body.student_id, body.session_id, route, ",".join(names) or "-", len(errors), tokens,
             (time.time() - started) * 1000, telemetry.trace_id())

    if not answer:
        answer = " ".join(errors) or "Sorry, I couldn't come up with an answer."
    return {"answer": answer, "sources": sources, "tool_calls": tool_calls, "errors": errors, "tokens": tokens,
            "trace_id": telemetry.trace_id(),
            "memory": {"working": turns[-12:], "turns": user_turns,
                       "episodic": [{"summary": m.content.parts[0].text, "created_at": m.timestamp}
                                    for m in recalled.memories]}}


@app.post("/session/end")
async def end_session(body: SessionIn):
    request_errors.set([])
    session = await session_service.get_session(app_name=APP, user_id=body.student_id, session_id=body.session_id)
    if session is None:
        return {"saved": False, "summary": None, "errors": ["This session has no messages yet."]}
    try:
        summary = await memory_service.add_session_to_memory(session)
    except Exception as e:
        llm_error(e)
        summary = None
    log.info("session_end student=%s session=%s saved=%s", body.student_id, body.session_id, bool(summary))
    return {"saved": bool(summary), "summary": summary, "errors": request_errors.get()}


# --- health ------------------------------------------------------------------
LLM_ENDPOINTS = {"groq": "https://api.groq.com/openai/v1/models", "openai": "https://api.openai.com/v1/models"}
_llm_cache = {"at": 0.0, "result": None}


def check_qdrant() -> dict:
    try:
        points = qdrant.count(FAQ_COLLECTION).count
    except UnexpectedResponse as e:
        if e.status_code == 404:
            report_error("RAG_EMPTY", "", dependency="qdrant", collection=FAQ_COLLECTION, detail="collection not found")
            return {"ok": False, "detail": f"collection {FAQ_COLLECTION} not found"}
        report_error("RAG_UNREACHABLE", "", dependency="qdrant", target=QDRANT_TARGET, detail=e)
        return {"ok": False, "detail": str(e)[:120]}
    except Exception as e:
        report_error("RAG_UNREACHABLE", "", dependency="qdrant", target=QDRANT_TARGET, detail=e or type(e).__name__)
        return {"ok": False, "detail": "unreachable"}
    if points == 0:
        report_error("RAG_EMPTY", "", dependency="qdrant", collection=FAQ_COLLECTION, detail="0 points")
        return {"ok": False, "detail": "0 points"}
    return {"ok": True, "detail": f"{points} FAQs"}


async def check_tools() -> dict:
    url = TOOLS_MCP_URL.rsplit("/mcp", 1)[0] + "/healthz"
    try:
        async with httpx.AsyncClient(timeout=2) as client:
            (await client.get(url)).raise_for_status()
        return {"ok": True, "detail": "reachable"}
    except Exception as e:
        report_error("TOOL_UNREACHABLE", "", dependency="campus-tools-mcp", target=TOOLS_MCP_URL,
                     detail=f"{type(e).__name__}: {e}")
        return {"ok": False, "detail": "unreachable"}


async def check_llm() -> dict:
    if time.time() - _llm_cache["at"] < 60 and _llm_cache["result"]:
        return _llm_cache["result"]
    result = {"ok": True, "detail": f"{LLM_PROVIDER}/{LLM_MODEL}"}
    if not LLM_API_KEY:
        report_error("LLM_KEY_MISSING", "", dependency="llm", provider=LLM_PROVIDER, detail="LLM_API_KEY is empty")
        result = {"ok": False, "detail": "API key missing"}
    elif LLM_PROVIDER in LLM_ENDPOINTS or LLM_PROVIDER == "gemini":
        if LLM_PROVIDER == "gemini":
            url, headers = "https://generativelanguage.googleapis.com/v1beta/models", {"x-goog-api-key": LLM_API_KEY}
        else:
            url, headers = LLM_ENDPOINTS[LLM_PROVIDER], {"Authorization": f"Bearer {LLM_API_KEY}"}
        try:
            async with httpx.AsyncClient(timeout=5) as client:
                status = (await client.get(url, headers=headers)).status_code
            if status in (400, 401, 403):
                report_error("LLM_AUTH_FAILED", "", dependency="llm", provider=LLM_PROVIDER, detail=f"{status} unauthorized")
                result = {"ok": False, "detail": f"{status} unauthorized"}
        except Exception as e:
            report_error("LLM_UNREACHABLE", "", dependency="llm", provider=LLM_PROVIDER, detail=f"{type(e).__name__}: {e}")
            result = {"ok": False, "detail": "unreachable"}
    _llm_cache.update(at=time.time(), result=result)
    return result


@app.get("/healthz")
async def healthz():
    deps = {"qdrant": await asyncio.to_thread(check_qdrant), "tools": await check_tools(), "llm": await check_llm()}
    return {"ok": all(d["ok"] for d in deps.values()), "dependencies": deps}


@app.get("/livez")
def livez():
    """Liveness/readiness probe: only says the process is up (dependencies may be down)."""
    return {"ok": True}
