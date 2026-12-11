"""incident-service: one MCP tool (report_incident) + a tiny incident board page.

  /mcp     MCP over streamable HTTP, used by agent-doctor (kagent)
  GET  /   incident board (auto-refreshes every 5 s)
  POST /clear  delete all incidents (used by scripts/reset.sh)
"""
import html
import logging
import os
import sqlite3
from datetime import datetime, timezone

from fastapi import FastAPI
from fastapi.responses import HTMLResponse, JSONResponse
from fastmcp import FastMCP

logging.basicConfig(level=logging.WARNING, format="%(levelname)s %(message)s")
log = logging.getLogger("incident-service")
log.setLevel(logging.INFO)
DB = os.getenv("DB_PATH", "/data/incidents.db")


def db():
    conn = sqlite3.connect(DB)
    conn.execute("""CREATE TABLE IF NOT EXISTS incidents (
        id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT, title TEXT, severity TEXT,
        affected_component TEXT, root_cause TEXT, evidence TEXT, suggested_fix TEXT)""")
    return conn


mcp = FastMCP("incident-service")


@mcp.tool
def report_incident(title: str, severity: str, affected_component: str, root_cause: str,
                    evidence: str, suggested_fix: str) -> dict:
    """File ONE incident after you have finished investigating.

    Args:
        title: short summary, e.g. "campus-agent cannot reach Qdrant".
        severity: "critical", "high", "medium" or "low".
        affected_component: the Kubernetes workload at fault, e.g. "deployment/qdrant".
        root_cause: one or two sentences explaining WHY it is failing.
        evidence: quote the exact log line(s) or event(s) that prove it.
        suggested_fix: a concrete kubectl command a human can run to fix it.
    """
    with db() as conn:
        cur = conn.execute(
            "INSERT INTO incidents (created_at, title, severity, affected_component, root_cause, evidence, suggested_fix)"
            " VALUES (?, ?, ?, ?, ?, ?, ?)",
            (datetime.now(timezone.utc).isoformat(timespec="seconds"), title, severity.lower(),
             affected_component, root_cause, evidence, suggested_fix))
        incident_id = cur.lastrowid
    log.info('incident_filed id=%s severity=%s component=%s title="%s"', incident_id, severity, affected_component, title)
    return {"incident_id": incident_id, "status": "filed"}


mcp_app = mcp.http_app(path="/mcp")
app = FastAPI(lifespan=mcp_app.lifespan)

COLOURS = {"critical": "#9b2c1f", "high": "#c4673f", "medium": "#d6a24a", "low": "#6f7d4a"}
PAGE = """<!doctype html><html><head><meta charset="utf-8"><title>Incident board</title>
<meta http-equiv="refresh" content="5">
<style>
 body{font-family:"Inter","Segoe UI",system-ui,sans-serif;margin:0;padding:28px;background:#f6efe6;color:#3b2a20}
 h1{margin:0 0 4px;color:#a3512f;font-weight:700} .sub{color:#8a7462;margin-bottom:18px}
 table{border-collapse:separate;border-spacing:0;width:100%;background:#fffaf4;font-size:14.5px;border:1px solid #e8dccb;border-radius:16px;overflow:hidden;box-shadow:0 8px 24px rgba(59,42,32,.07)}
 th,td{border-bottom:1px solid #efe4d6;padding:11px 12px;text-align:left;vertical-align:top}
 th{background:#c4673f;color:#fff8f0;font-size:12px;text-transform:uppercase;letter-spacing:1px} .sev{color:#fff;padding:3px 10px;border-radius:999px;font-weight:600;font-size:12px}
 code{white-space:pre-wrap;font-size:12.5px;background:#faf4ec;padding:4px 6px;border-radius:6px;display:block}
</style></head><body>
<h1>Incident board</h1><div class="sub">Filed by <b>agent-doctor</b> (kagent). Refreshes every 5 seconds.</div>
<table><tr><th>#</th><th>Time (UTC)</th><th>Severity</th><th>Component</th><th>Title</th>
<th>Root cause</th><th>Evidence</th><th>Suggested fix</th></tr>{rows}</table></body></html>"""


@app.get("/", response_class=HTMLResponse)
def board():
    with db() as conn:
        rows = conn.execute("SELECT * FROM incidents ORDER BY id DESC").fetchall()
    e = html.escape
    out = "".join(
        f"<tr><td>{r[0]}</td><td>{e(r[1])}</td>"
        f"<td><span class='sev' style='background:{COLOURS.get(r[3], '#475569')}'>{e(r[3])}</span></td>"
        f"<td>{e(r[4])}</td><td>{e(r[2])}</td><td>{e(r[5])}</td>"
        f"<td><code>{e(r[6])}</code></td><td><code>{e(r[7])}</code></td></tr>" for r in rows)
    return PAGE.replace("{rows}", out or "<tr><td colspan='8'>No incidents yet. All quiet.</td></tr>")


@app.get("/api/incidents")
def list_incidents():
    with db() as conn:
        conn.row_factory = sqlite3.Row
        return [dict(r) for r in conn.execute("SELECT * FROM incidents ORDER BY id DESC")]


@app.post("/clear")
def clear():
    with db() as conn:
        conn.execute("DELETE FROM incidents")
    log.info("incidents_cleared")
    return JSONResponse({"status": "cleared"})


@app.get("/healthz")
def healthz():
    return {"status": "ok"}


app.mount("/", mcp_app)  # serves /mcp; mounted last so the routes above win
