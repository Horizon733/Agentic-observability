"""RAG over the PDU FAQ: local embeddings (fastembed) + Qdrant."""
import os

from fastembed import TextEmbedding
from qdrant_client import QdrantClient
from qdrant_client.http.exceptions import UnexpectedResponse

from config import FAQ_COLLECTION, QDRANT_URL, report_error

# The model files are baked into the image at build time, so nothing downloads at runtime.
EMBED_MODEL = "BAAI/bge-small-en-v1.5"   # 384 dimensions
embedder = TextEmbedding(EMBED_MODEL, cache_dir=os.getenv("FASTEMBED_CACHE", "/models"), threads=1)
qdrant = QdrantClient(url=QDRANT_URL, timeout=5, check_compatibility=False)
QDRANT_TARGET = QDRANT_URL.split("//")[-1]


def embed_query(text: str) -> list[float]:
    return next(iter(embedder.query_embed(text))).tolist()


def embed_passages(texts: list[str]) -> list[list[float]]:
    return [v.tolist() for v in embedder.passage_embed(texts, batch_size=8)]  # small batches = low peak RAM


def search_faqs(query: str) -> dict:
    """Search the official Pune Demo University (PDU) FAQ knowledge base.

    Use this for ANY question about PDU: admissions, application status, fees,
    scholarships, hostel, mess/food, placements, academics, campus life,
    international students, certificates and contacts.

    Args:
        query: the student's question, rephrased as a short search query.

    Returns:
        {"results": [{"category", "question", "answer"}, ...]} with up to 4 matches,
        or {"error": "..."} if the knowledge base is unavailable.
    """
    try:
        # [M1] embed the question and ask Qdrant for the 4 nearest FAQs
        hits = qdrant.query_points(FAQ_COLLECTION, query=embed_query(query), limit=4).points
    except UnexpectedResponse as e:
        if e.status_code == 404:
            report_error("RAG_EMPTY", "My FAQ knowledge base is empty right now, so I can't look up PDU facts.",
                         dependency="qdrant", collection=FAQ_COLLECTION, detail="collection not found")
            return {"error": "The FAQ knowledge base is empty. Say you don't know."}
        report_error("RAG_UNREACHABLE", "I can't reach the knowledge base right now.",
                     dependency="qdrant", target=QDRANT_TARGET, detail=e)
        return {"error": "The FAQ knowledge base is unreachable."}
    except Exception as e:
        report_error("RAG_UNREACHABLE", "I can't reach the knowledge base right now.",
                     dependency="qdrant", target=QDRANT_TARGET, detail=e or type(e).__name__)
        return {"error": "The FAQ knowledge base is unreachable."}

    if not hits:
        report_error("RAG_EMPTY", "My FAQ knowledge base is empty right now, so I can't look up PDU facts.",
                     dependency="qdrant", collection=FAQ_COLLECTION, detail="0 points")
        return {"error": "The FAQ knowledge base is empty. Say you don't know."}
    # [M1] return category, question and answer of every hit (the LLM cites the category)
    return {"results": [{k: h.payload[k] for k in ("category", "question", "answer")} for h in hits]}
