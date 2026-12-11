# Build from the repo root:  docker build -f services/campus-tools-mcp/Dockerfile -t pdu/campus-tools-mcp:0.1.0 .
FROM python:3.12-slim
ENV PYTHONUNBUFFERED=1 DATA_DIR=/app/data
WORKDIR /app
COPY services/campus-tools-mcp/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY data/programs.json data/search_cache.json /app/data/
COPY services/campus-tools-mcp/*.py /app/
USER 1000
EXPOSE 8001
CMD ["python", "server.py"]
