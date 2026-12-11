# Build from the repo root:  docker build -f services/incident-service/Dockerfile -t pdu/incident-service:0.1.0 .
FROM python:3.12-slim
ENV PYTHONUNBUFFERED=1 DB_PATH=/data/incidents.db
WORKDIR /app
COPY services/incident-service/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt && mkdir -p /data && chown 1000 /data
COPY services/incident-service/*.py /app/
USER 1000
EXPOSE 8080
CMD ["uvicorn", "server:app", "--host", "0.0.0.0", "--port", "8080", "--log-level", "warning"]
