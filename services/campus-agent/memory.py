"""Episodic memory: a small ADK memory service backed by Qdrant.

Why not the built-in options?
  * InMemoryMemoryService keeps everything in a Python dict, so every pod
    restart (and we restart pods a lot in this workshop!) wipes all memories.
  * Managed memory services (e.g. Vertex AI Memory Bank) need a cloud account
    and billing, which attendees don't have on a laptop.
Qdrant is already running for RAG, so one more collection costs nothing.
"""
import uuid
from datetime import datetime, timezone

from google.adk.memory import BaseMemoryService
from google.adk.memory.base_memory_service import SearchMemoryResponse
from google.adk.memory.memory_entry import MemoryEntry
from google.genai import types
from qdrant_client import models

from config import EPISODE_COLLECTION, llm_text, report_error
from rag import QDRANT_TARGET, embed_passages, embed_query, qdrant

SUMMARY_PROMPT = """Summarise this helpdesk conversation with student "{name}" in 2-3 sentences.
Mention what they asked about and any personal details they shared (degree, percentage, category, goals).
Write in third person, e.g. "Diya asked about ... she has 68% in B.Sc."

{transcript}"""


class QdrantMemoryService(BaseMemoryService):

    def ensure_collection(self) -> None:
        if not qdrant.collection_exists(EPISODE_COLLECTION):
            qdrant.create_collection(EPISODE_COLLECTION, vectors_config=models.VectorParams(
                size=384, distance=models.Distance.COSINE))

    async def add_session_to_memory(self, session) -> str | None:
        lines = [f"{e.author}: {p.text}" for e in session.events if e.content and e.content.parts
                 for p in e.content.parts if p.text and not p.thought]
        if not any(line.startswith("user:") for line in lines):
            return None  # nothing worth remembering
        name = session.state.get("student_name", session.user_id)
        summary = await llm_text(SUMMARY_PROMPT.format(name=name, transcript="\n".join(lines[-40:])))
        try:
            self.ensure_collection()
            # [M3] store the summary in Qdrant: vector = embed_passages([summary])[0], payload has student_id
            qdrant.upsert(EPISODE_COLLECTION, points=[models.PointStruct(
                id=str(uuid.uuid4()), vector=embed_passages([summary])[0],
                payload={"student_id": session.user_id, "session_id": session.id,
                         "created_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
                         "summary": summary})])
        except Exception as e:
            report_error("MEMORY_WRITE_FAILED", "I couldn't save this session to memory.",
                         dependency="qdrant", target=QDRANT_TARGET, collection=EPISODE_COLLECTION, detail=e)
            return None
        return summary

    async def search_memory(self, *, app_name: str, user_id: str, query: str) -> SearchMemoryResponse:
        try:
            # [M3] search this student's past summaries only (filter on student_id), top 3
            hits = qdrant.query_points(
                EPISODE_COLLECTION, query=embed_query(query), limit=3,
                query_filter=models.Filter(must=[models.FieldCondition(
                    key="student_id", match=models.MatchValue(value=user_id))])).points
        except Exception as e:
            report_error("MEMORY_UNREACHABLE", "I can't recall our past sessions right now.",
                         dependency="qdrant", target=QDRANT_TARGET, collection=EPISODE_COLLECTION, detail=e)
            return SearchMemoryResponse(memories=[])
        return SearchMemoryResponse(memories=[
            MemoryEntry(content=types.Content(role="user", parts=[types.Part(text=h.payload["summary"])]),
                        author="past_session", timestamp=h.payload["created_at"])
            for h in hits])
