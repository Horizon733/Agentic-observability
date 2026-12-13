"""OpenTelemetry for campus-agent. Off unless the Deployment sets OTEL_EXPORTER_OTLP_ENDPOINT.

With it set, ADK exports a span for every agent run, LLM call and tool call (with token counts),
GenAI metrics (tokens, latency), and our log lines become OTLP logs that carry the trace_id.
ADK also passes the trace context to campus-tools-mcp inside each MCP call, so one question
is one trace across both services."""
import logging
import os
import socket

from opentelemetry import trace

tracer = trace.get_tracer("campus-agent")


def setup(service: str) -> bool:
    if not os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT"):
        return False
    os.environ.setdefault("OTEL_SERVICE_NAME", service)
    # one metric series per pod, so counters that restart at 0 in a new pod don't mix with the old pod's
    os.environ.setdefault("OTEL_RESOURCE_ATTRIBUTES", f"service.instance.id={socket.gethostname()}")
    from google.adk.telemetry.setup import maybe_set_otel_providers
    from opentelemetry._logs import get_logger_provider
    from opentelemetry.sdk._logs import LoggingHandler

    maybe_set_otel_providers()   # reads the standard OTEL_* env vars: traces, metrics and logs over OTLP
    # stdout first (kubectl logs, and so agent-doctor, read it): basicConfig does nothing once a handler exists.
    logging.basicConfig(level=logging.WARNING, format="%(levelname)s %(message)s")
    logging.getLogger().addHandler(LoggingHandler(level=logging.INFO, logger_provider=get_logger_provider()))
    return True


def trace_id() -> str:
    """The current trace id (paste it into Jaeger's search box), or '-' when tracing is off."""
    ctx = trace.get_current_span().get_span_context()
    return format(ctx.trace_id, "032x") if ctx.is_valid else "-"
