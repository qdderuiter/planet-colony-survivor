"""Measures ticket throughput for a time window, so workflow changes can be compared like for like.

Reads merged PRs from GitHub (`gh` CLI) and, when present, the job history that tools/local-compute.ps1 writes.
Usage: python tools/workflow_metrics.py --since 2026-12-13T06:00Z --until 2026-12-14T06:00Z
Prints a Markdown report; docs/benchmark-workflow.md records the results and how to read them.
"""
import argparse
import json
import math
import os
import re
import statistics
import subprocess
from datetime import datetime
from pathlib import Path

PR_FIELDS = "number,title,headRefName,body,createdAt,mergedAt,additions,deletions,changedFiles"
PR_DETAIL_FIELDS = "commits,comments,reviews"  # too heavy for a bulk list query, fetched per PR
PR_LIMIT = 200  # more than a week of merges
LINKED_ISSUE = re.compile(r"(?:closes|fixes|resolves)\s+#(\d+)", re.IGNORECASE)  # "Closes #178" -> 178
AGENT_TAG = re.compile(r"\[(Claude|Codex|Gemini|Shared)\]")  # issue titles carry the owner, e.g. "[P2 · 43] [Claude] ..."
CHANGES_RE = re.compile(r"CHANGES NEEDED|REQUEST CHANGES|CHANGES_REQUESTED", re.IGNORECASE)
IMAGE_RE = re.compile(r"\.png", re.IGNORECASE)
DEFAULT_LOG = Path(os.environ.get("LOCALAPPDATA", "")) / "planet-colony-survivor" / "compute-history.jsonl"
SLOT_TIMEOUT_EXIT = 75  # local-compute.ps1: gave up waiting for the slot
KILLED_EXITS = (124, 137)  # local-compute.ps1: run-time limit, RAM safety stop


def gh_json(args: list[str]) -> list | dict:
	out = subprocess.run(["gh", *args], check=True, capture_output=True, text=True, encoding="utf-8").stdout
	return json.loads(out)


def parse_time(text: str) -> datetime:
	return datetime.fromisoformat(text.replace("Z", "+00:00"))


def hours_between(start: str, end: str) -> float:
	return (parse_time(end) - parse_time(start)).total_seconds() / 3600


def median(values: list[float]) -> float:
	return round(statistics.median(values), 1) if values else 0.0


def p90(values: list[float]) -> float:
	if not values:
		return 0.0
	ordered = sorted(values)
	return round(ordered[math.ceil(0.9 * len(ordered)) - 1], 1)  # nearest-rank: the 9th of 10


def agent_of(pr: dict, issue_titles: dict[int, str]) -> str:
	match = LINKED_ISSUE.search(pr["body"] or "")
	if match:
		tag = AGENT_TAG.search(issue_titles.get(int(match.group(1)), ""))
		if tag:
			return tag.group(1)
	prefix = pr["headRefName"].split("/")[0].lower()
	return {"codex": "Codex", "gemini": "Gemini", "claude": "Claude"}.get(prefix, "Coordinator/other")


def pr_report(since: str, until: str) -> list[str]:
	prs = gh_json(["pr", "list", "--state", "merged", "--limit", str(PR_LIMIT),
		"--search", f"merged:{since}..{until}", "--json", PR_FIELDS])
	for pr in prs:
		pr.update(gh_json(["pr", "view", str(pr["number"]), "--json", PR_DETAIL_FIELDS]))
	if len(prs) == PR_LIMIT:
		print(f"Warning: hit the {PR_LIMIT} PR limit, so this window is truncated.\n")
	linked = {int(m.group(1)) for pr in prs for m in [LINKED_ISSUE.search(pr["body"] or "")] if m}
	issue_titles = {n: gh_json(["issue", "view", str(n), "--json", "title"])["title"] for n in linked}
	tickets = [pr for pr in prs if LINKED_ISSUE.search(pr["body"] or "")]

	def fix_pushes(pr: dict) -> int:  # commits made after the PR was opened: review and evidence fix rounds
		opened = parse_time(pr["createdAt"])
		return sum(1 for c in pr["commits"] if parse_time(c["committedDate"]) > opened)

	def change_requests(pr: dict) -> int:
		texts = [c["body"] for c in pr["comments"]] + [r.get("body", "") + " " + r.get("state", "") for r in pr["reviews"]]
		return sum(1 for t in texts if CHANGES_RE.search(t or ""))

	by_agent: dict[str, int] = {}
	for pr in tickets:
		by_agent[agent_of(pr, issue_titles)] = by_agent.get(agent_of(pr, issue_titles), 0) + 1
	lead = [hours_between(pr["createdAt"], pr["mergedAt"]) for pr in tickets]
	pushes = [fix_pushes(pr) for pr in tickets]
	lines = [
		"| Metric | Value |", "|---|---|",
		f"| PRs merged | {len(prs)} |",
		f"| Ticket PRs (body links an issue with Closes #N) | {len(tickets)} |",
		f"| Ticket PRs by agent | {', '.join(f'{k} {v}' for k, v in sorted(by_agent.items())) or 'none'} |",
		f"| Open to merge, hours (median / p90) | {median(lead)} / {p90(lead)} |",
		f"| Commits after the PR opened (median / total) | {median(pushes)} / {sum(pushes)} |",
		f"| Ticket PRs merged with no commit after opening | {sum(1 for n in pushes if n == 0)} |",
		f"| Change requests posted on the PR (total) | {sum(change_requests(pr) for pr in tickets)} |",
		f"| Lines changed per ticket PR (median) | {median([pr['additions'] + pr['deletions'] for pr in tickets])} |",
		f"| Files changed per ticket PR (median) | {median([pr['changedFiles'] for pr in tickets])} |",
		f"| Images embedded per ticket PR (median) | {median([len(IMAGE_RE.findall(pr['body'] or '')) for pr in tickets])} |",
	]
	lines += ["", "| PR | Agent | Hours open | Commits after opening | Lines | Images |", "|---|---|---|---|---|---|"]
	for pr in sorted(tickets, key=lambda p: p["mergedAt"]):
		lines.append(f"| #{pr['number']} | {agent_of(pr, issue_titles)} | {round(hours_between(pr['createdAt'], pr['mergedAt']), 1)} "
			f"| {fix_pushes(pr)} | {pr['additions'] + pr['deletions']} | {len(IMAGE_RE.findall(pr['body'] or ''))} |")
	return lines


def compute_report(since: str, until: str, log: Path) -> list[str]:
	if not log.exists():
		return [f"No compute history at `{log}` (local-compute.ps1 logs jobs from 2026-12-14 on)."]
	start, end = parse_time(since), parse_time(until)
	jobs = []
	for line in log.read_text(encoding="utf-8-sig").splitlines():
		if not line.strip():
			continue
		job = json.loads(line)
		queued = datetime.fromisoformat(job["queued"]).astimezone()  # the wrapper writes local time
		if start <= queued <= end:
			jobs.append(job)
	if not jobs:
		return ["No compute jobs in this window."]
	kinds: dict[str, list[dict]] = {}
	for job in jobs:
		label = job["label"].lower()
		kind = "tests" if "test" in label else "screenshot" if "shot" in label else "import" if "import" in label else job["exe"]
		kinds.setdefault(kind, []).append(job)
	lines = ["| Jobs | Count | Run minutes (total) | Wait minutes (median / p90) |", "|---|---|---|---|"]
	for kind, group in sorted(kinds.items()):
		waits = [j["waitMin"] for j in group]
		lines.append(f"| {kind} | {len(group)} | {round(sum(j['runMin'] for j in group))} | {median(waits)} / {p90(waits)} |")
	lanes: dict[str, list[dict]] = {}
	for job in jobs:
		lane = job.get("lane")
		if lane:
			lanes.setdefault(lane, []).append(job)
	if lanes:
		lines += ["", "| Lane | Count | Run minutes (total) | Wait minutes (median / p90) |", "|---|---|---|---|"]
		for lane, group in sorted(lanes.items()):
			waits = [j["waitMin"] for j in group]
			lines.append(f"| {lane} | {len(group)} | {round(sum(j['runMin'] for j in group), 1)} | {median(waits)} / {p90(waits)} |")
	lines += ["",
		f"Slot timeouts (exit {SLOT_TIMEOUT_EXIT}): {sum(1 for j in jobs if j['exit'] == SLOT_TIMEOUT_EXIT)}. "
		f"Killed jobs (exit {'/'.join(map(str, KILLED_EXITS))}): {sum(1 for j in jobs if j['exit'] in KILLED_EXITS)}."]
	return lines


def main() -> None:
	parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
	parser.add_argument("--since", required=True, help="window start, ISO UTC, e.g. 2026-12-13T06:00Z")
	parser.add_argument("--until", required=True, help="window end, ISO UTC")
	parser.add_argument("--compute-log", type=Path, default=DEFAULT_LOG)
	args = parser.parse_args()
	print(f"## Window {args.since} to {args.until}\n\n### Pull requests\n")
	print("\n".join(pr_report(args.since, args.until)))
	print("\n### Godot and Blender slot\n")
	print("\n".join(compute_report(args.since, args.until, args.compute_log)))


if __name__ == "__main__":
	main()
