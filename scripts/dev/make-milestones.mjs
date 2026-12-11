#!/usr/bin/env node
// Workshop authors only. Builds the milestone git history from the authoring source.
//
// The authoring source marks every milestone region like this:
//     # >>> M2 TODO: what the attendee should do
//     <the real code>
//     # --- stub
//     # <starter code, commented out>
//     # <<< M2
//
// For each state it writes the tree and commits it, then tags:
//   step-N-start : milestones >= N show only the stub + "TODO"
//   step-N-done  : milestones <= N are solved, later ones are still stubs
// The last commit (step-5-done) is the full solution; `main` ends there.
//
// Usage (from the repo root, with the authoring source checked out):
//   node scripts/dev/make-milestones.mjs --render <N> <start|done> <outDir>   # just write one state
//   node scripts/dev/make-milestones.mjs --commit                              # write all states as commits + tags
import { execSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const MILESTONES = [1, 2, 3, 4, 5];
const TITLES = {
  1: "M1 · ADK agent answers from the FAQ (RAG on Qdrant)",
  2: "M2 · Tools over MCP (web_search, match_eligibility)",
  3: "M3 · Memory (sessions + episodic memory in Qdrant)",
  4: "M4 · agent-doctor on kagent (read-only tools + incidents)",
  5: "M5 · Structured error logs, then break it and let the doctor find it",
};
const START = /^(\s*)# >>> M(\d) TODO: (.*)$/;

export function render(text, n, phase) {
  const out = [];
  const lines = text.split("\n");
  for (let i = 0; i < lines.length; i++) {
    const m = lines[i].match(START);
    if (!m) { out.push(lines[i]); continue; }
    const [, ind, ms, desc] = m;
    const real = [], stub = [];
    let part = real;
    for (i++; i < lines.length && lines[i].trim() !== `# <<< M${ms}`; i++) {
      if (lines[i].trim() === "# --- stub") { part = stub; continue; }
      part.push(lines[i]);
    }
    const solved = +ms < n || (+ms === n && phase === "done");
    if (solved) {
      out.push(`${ind}# [M${ms}] ${desc}`, ...real);
    } else {
      out.push(`${ind}# TODO(M${ms}): ${desc}`, ...stub.map((l) => l.replace(/^(\s*)# ?/, "$1")));
    }
  }
  return out.join("\n");
}

function files() {
  return execSync("git ls-files -co --exclude-standard", { encoding: "utf8" })
    .split("\n").filter(Boolean).filter((f) => fs.existsSync(f));
}

function writeState(n, phase, dir) {
  for (const f of files()) {
    const dst = path.join(dir, f);
    fs.mkdirSync(path.dirname(dst), { recursive: true });
    const buf = fs.readFileSync(f);
    if (/\.(py|ya?ml|sh)$/.test(f) && buf.includes("# >>> M")) {
      fs.writeFileSync(dst, render(buf.toString("utf8"), n, phase));
    } else {
      fs.writeFileSync(dst, buf);
    }
  }
}

const [mode, ...args] = process.argv.slice(2);
if (mode === "--render") {
  const [n, phase, dir] = args;
  writeState(+n, phase, dir);
} else if (mode === "--commit") {
  const sh = (c) => execSync(c, { stdio: "inherit" });
  for (const n of MILESTONES) {
    for (const phase of ["start", "done"]) {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), `ms-${n}-${phase}-`));
      writeState(n, phase, dir);
      const tag = `step-${n}-${phase}`;
      sh(`git --work-tree="${dir}" add -A`);
      sh(`git ls-files -z "scripts/*.sh" "scripts/dev/*.mjs" | xargs -0 git update-index --chmod=+x`);  // exec bit, even from Windows
      const trailer = process.env.COMMIT_TRAILER ? ` -m "${process.env.COMMIT_TRAILER}"` : "";
      sh(`git --work-tree="${dir}" commit -q --allow-empty -m "${tag}: ${TITLES[n]}"${trailer}`);
      sh(`git tag -f ${tag}`);
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
  sh("git reset -q");  // index back in sync with the working tree
} else {
  console.error("usage: make-milestones.mjs --render <N> <start|done> <dir> | --commit");
  process.exit(1);
}
