"""campus-tools-mcp: an MCP server (streamable HTTP) with two tools for campus-agent."""
import logging

from fastmcp import FastMCP
from starlette.responses import JSONResponse

import eligibility
import search
import telemetry

logging.basicConfig(level=logging.WARNING, format="%(levelname)s %(message)s")
log = logging.getLogger("campus-tools")
log.setLevel(logging.INFO)
telemetry.setup("campus-tools-mcp")   # before FastMCP, so its tool spans are exported

mcp = FastMCP("campus-tools")


@mcp.tool
def web_search(query: str, max_results: int = 3) -> list[dict]:
    """Search the public web. Use ONLY to compare Pune Demo University (PDU) with
    other universities (rankings, fees, placements, programmes) or for facts that
    are not about PDU. Do not use it for PDU policies; use search_faqs for those.
    Returns a list of {title, url, snippet, source}."""
    results = search.web_search(query, min(max_results, 3))  # small results = fewer LLM tokens
    log.info('tool=web_search query="%s" results=%d source=%s', query, len(results),
             results[0]["source"] if results else "none")
    return results


# One decorator makes it an MCP tool; the docstring IS the tool description the LLM reads.
@mcp.tool
def match_eligibility(degree: str, specialisation: str, percentage: float, target_level: str,
                      entrance_exam: str | None = None, work_experience_years: int = 0,
                      category: str = "general") -> dict:
    """Check which PDU postgraduate or PhD programmes a student is eligible for.

    Args:
        degree: highest completed degree, e.g. "B.Sc", "B.Tech", "M.Sc", "MBA".
        specialisation: subject of that degree, e.g. "Physics", "Computer Engineering".
        percentage: aggregate percentage in that degree (convert CGPA x 10 - 5 if needed).
        target_level: "postgraduate" or "phd".
        entrance_exam: exam taken or planned, e.g. "GATE", "CAT", "PDU-CET", "NET", "PET".
        work_experience_years: full years of work experience.
        category: "general", "sc", "st", "obc", "ews" or "pwd" (reserved categories get 5% relaxation).

    Returns {eligible: [...], not_eligible: [{program, reason}], suggestions: [...]}.
    """
    level = target_level.lower().strip()
    if level not in ("postgraduate", "phd"):
        level = "phd" if "phd" in level else "postgraduate"
    result = eligibility.check(degree, specialisation, percentage, level, entrance_exam,
                               work_experience_years, category)
    log.info("tool=match_eligibility degree=%s level=%s eligible=%d", degree, level, len(result["eligible"]))
    return result


@mcp.custom_route("/healthz", methods=["GET"])
async def healthz(request):
    return JSONResponse({"status": "ok"})


if __name__ == "__main__":
    # stateless: no session lives in this pod, so clients keep working after it restarts
    mcp.run(transport="http", host="0.0.0.0", port=8001, path="/mcp", show_banner=False, stateless_http=True)
