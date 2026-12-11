# Build from the repo root:  docker build -f services/campus-agent/Dockerfile -t pdu/campus-agent:0.1.0 .
FROM python:3.12-slim
ENV PYTHONUNBUFFERED=1 DATA_DIR=/app/data FASTEMBED_CACHE=/models
WORKDIR /app
COPY services/campus-agent/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
# Download the embedding model now, so nothing is downloaded at runtime (venue Wi-Fi!).
RUN python -c "from fastembed import TextEmbedding; TextEmbedding('BAAI/bge-small-en-v1.5', cache_dir='/models')" \
 && mkdir -p /data && chown -R 1000 /data /models
COPY data/faqs.json /app/data/
COPY services/campus-agent/*.py /app/
COPY services/campus-agent/static /app/static
USER 1000
EXPOSE 8000
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8000", "--log-level", "warning"]
