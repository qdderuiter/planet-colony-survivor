"""Prints the routing overview of every open ticket as Markdown, straight from GitHub issues.

Replaces the hand-kept docs/routing-manifest.md, which drifted from the labels it copied.
Labels and milestones stay the source of truth (see docs/coordinator.md); this only reads them.
Usage: python tools/routing_manifest.py [--out routing.md]
"""
import argparse
import json
import re
import subprocess
import sys

ISSUE_LIMIT = 500  # well above the open backlog
ISSUE_FIELDS = "number,title,labels,milestone"
# "[P2 · 43.1] [Claude] Settler jobs" -> priority "P2", sequence "43.1", rest "[Claude] Settler jobs"
TITLE_RE = re.compile(r"^\[(P\d)\s*·\s*([\d.]+)\]\s*(.*)$")
ROUTING_PREFIXES = ("agent:", "model:", "effort:")
STATUS_LABELS = ("status:in-progress", "status:review", "status:blocked", "needs:mockup", "mockup:approved")


def gh_json(args: list[str]) -> list:
	out = subprocess.run(["gh", *args], check=True, capture_output=True, text=True, encoding="utf-8").stdout
	return json.loads(out)


def _label(names: set[str], prefix: str) -> str:
	found = sorted(n.removeprefix(prefix) for n in names if n.startswith(prefix))
	return ", ".join(found) if found else "**missing**"


def _sort_key(issue: dict) -> tuple:
	m = TITLE_RE.match(issue["title"])
	if m is None:
		return ("P9", (), issue["number"])
	sequence = tuple(int(part) for part in m.group(2).split(".") if part)
	return (m.group(1), sequence, issue["number"])


def build_report(issues: list[dict]) -> str:
	lines = ["# Routing overview", "", "Generated from open issues; labels are authoritative. Check live claims before dispatch.", ""]
	groups: dict[str, list[dict]] = {}
	for issue in sorted(issues, key=_sort_key):
		names = {label["name"] for label in issue["labels"]}
		if "tracker" in names:
			group = "Trackers"
		else:
			m = TITLE_RE.match(issue["title"])
			group = m.group(1) if m else "Unprioritised"
		groups.setdefault(group, []).append(issue)
	order = ["Trackers", "P1", "P2", "P3"] + sorted(g for g in groups if g not in ("Trackers", "P1", "P2", "P3"))
	for group in order:
		if group not in groups:
			continue
		lines += [f"## {group}", "", "| Issue | Agent | Model | Effort | Milestone | Status | Title |", "| --- | --- | --- | --- | --- | --- | --- |"]
		for issue in groups[group]:
			names = {label["name"] for label in issue["labels"]}
			status = ", ".join(n for n in STATUS_LABELS if n in names)
			milestone = (issue.get("milestone") or {}).get("title", "")
			title = issue["title"].replace("|", "\\|")
			agent, model, effort = (_label(names, p) for p in ROUTING_PREFIXES)
			lines.append(f"| #{issue['number']} | {agent} | {model} | {effort} | {milestone} | {status} | {title} |")
		lines.append("")
	return "\n".join(lines)


def main() -> None:
	parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
	parser.add_argument("--out", help="write the report to this file instead of printing it")
	args = parser.parse_args()
	issues = gh_json(["issue", "list", "--state", "open", "--limit", str(ISSUE_LIMIT), "--json", ISSUE_FIELDS])
	report = build_report(issues)
	if args.out:
		with open(args.out, "w", encoding="utf-8", newline="\n") as f:
			f.write(report + "\n")
	else:
		sys.stdout.reconfigure(encoding="utf-8")  # titles carry "·" and "×"; the Windows console code page can't
		print(report)


if __name__ == "__main__":
	main()
