"""Load data/faqs.json into the Qdrant collection `pdu_faqs` (idempotent).

Run by the Kubernetes Job `seed-faqs`, which reuses the campus-agent image.
Point ids are derived from FAQ ids, so running it twice just overwrites.
"""
import json
import os
import sys
import time
import uuid

from qdrant_client import models

from config import FAQ_COLLECTION, log
from memory import QdrantMemoryService
from rag import embed_passages, qdrant

faqs = json.load(open(os.path.join(os.getenv("DATA_DIR", "/app/data"), "faqs.json"), encoding="utf-8"))

for attempt in range(30):  # wait for Qdrant to come up
    try:
        qdrant.get_collections()
        break
    except Exception as e:
        log.info("waiting for qdrant (%s)", type(e).__name__)
        time.sleep(2)
else:
    sys.exit("qdrant never became reachable")

if not qdrant.collection_exists(FAQ_COLLECTION):
    qdrant.create_collection(FAQ_COLLECTION, vectors_config=models.VectorParams(size=384, distance=models.Distance.COSINE))

vectors = embed_passages([f"{f['category']}: {f['question']} {f['answer']}" for f in faqs])
qdrant.upsert(FAQ_COLLECTION, points=[
    models.PointStruct(id=str(uuid.uuid5(uuid.NAMESPACE_URL, f["id"])), vector=v, payload=f)
    for f, v in zip(faqs, vectors)])
QdrantMemoryService().ensure_collection()
log.info("seeded collection=%s faqs=%d total_points=%d", FAQ_COLLECTION, len(faqs), qdrant.count(FAQ_COLLECTION).count)
