"""Deterministic eligibility rules for PDU postgraduate and PhD programmes.

No LLM here: plain Python that reads data/programs.json, so the result is
predictable and easy to explain on a slide.
"""
import json
import os

DATA_DIR = os.getenv("DATA_DIR", "/app/data")
with open(os.path.join(DATA_DIR, "programs.json"), encoding="utf-8") as f:
    PROGRAMS = json.load(f)

RESERVED = {"sc", "st", "obc", "pwd", "ews"}


def _norm(text: str) -> str:
    """'B.Tech' -> 'btech', 'M.Sc ' -> 'msc' (so spelling variants still match)."""
    return "".join(ch for ch in (text or "").lower() if ch.isalnum())


def check(degree, specialisation, percentage, target_level, entrance_exam=None,
          work_experience_years=0, category="general"):
    eligible, not_eligible, suggestions = [], [], []
    deg, spec = _norm(degree), (specialisation or "").lower()
    exam = (entrance_exam or "").upper().replace(" ", "")
    relaxed = category.lower() in RESERVED

    for p in PROGRAMS:
        if p["level"] != target_level:
            continue
        name = p["program"]

        degrees = [_norm(d) for d in p["accepted_degrees"]]
        if "any" not in degrees and deg not in degrees:
            not_eligible.append({"program": name, "reason": f"needs one of: {', '.join(p['accepted_degrees'])}"})
            continue

        specs = p["accepted_specialisations"]
        if "any" not in specs and not any(s in spec for s in specs):
            not_eligible.append({"program": name, "reason": f"specialisation should be in: {', '.join(specs)}"})
            continue

        cutoff = p["min_percentage"] - (p["relaxation_percent"] if relaxed else 0)
        if percentage < cutoff:
            not_eligible.append({"program": name, "reason": f"minimum {cutoff}% required, you have {percentage}%"})
            continue

        if work_experience_years < p.get("min_work_experience_years", 0):
            not_eligible.append({"program": name, "reason": f"needs {p['min_work_experience_years']} years of work experience"})
            continue

        entry = {"program": name, "seats": p["seats"], "duration": p["duration"],
                 "entrance_exam": " / ".join(p["entrance_exam"]), "minimum_percentage": cutoff}
        if p.get("note"):
            entry["note"] = p["note"]
        if exam and exam not in [e.upper() for e in p["entrance_exam"]]:
            entry["action_needed"] = f"{entrance_exam} is not accepted; take {' or '.join(p['entrance_exam'])}"
        elif not exam:
            entry["action_needed"] = f"qualify in {' or '.join(p['entrance_exam'])}"
        eligible.append(entry)

    if not eligible:
        suggestions.append("No direct match. Consider a bridge course or a programme that accepts 'any' degree (e.g. MBA, M.A Economics).")
    if any("action_needed" in e for e in eligible):
        suggestions.append("Register for the required entrance exam early; PDU-CET applications close on 31 March.")
    if relaxed:
        suggestions.append("A 5% relaxation in minimum marks was applied for your reserved category.")
    return {"eligible": eligible, "not_eligible": not_eligible, "suggestions": suggestions}
