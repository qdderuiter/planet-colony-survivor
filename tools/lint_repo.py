#!/usr/bin/env python3
"""Validate Godot sources, metadata and tracked repository files."""
from __future__ import annotations

import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
HEADER_LINES = 6
MOCKUP_FILES = {"spec.md", "game.png", "elevations.png", "three-quarter.png", "top.png", "scale.png"}
# Match only complete, single-line declarations with no return annotation.
UNTYPED_FUNCTION = re.compile(r"^(?:static )?func \w+\(.*\)\s*:")

SNAKE_GD_RE = re.compile(r"^[a-z0-9_]+\.gd$")
CONST_RE = re.compile(r"^const\s+([A-Za-z_][A-Za-z0-9_]*)\b")
UPPER_SNAKE_RE = re.compile(r"^_?[A-Z][A-Z0-9_]*$")
CLASS_RE = re.compile(r"^class_name\s+([A-Za-z_][A-Za-z0-9_]*)\b")
PASCAL_RE = re.compile(r"^[A-Z][A-Za-z0-9]*$")
SCRATCH_RE = re.compile(r"(^|/)tmp_.*\.png(\.import)?$|(^|/)__pycache__/|\.pyc$")
# Python examples like g["render"](d) in README are code, not Markdown links.
CODE_RE = re.compile(r"```.*?```|`[^`\n]*`", re.DOTALL)
LINK_RE = re.compile(r"\[[^\]]+\]\(([^)#]+)(?:#[^)]*)?\)")
SPACE_INDENT_RE = re.compile(r"^\t* ")


def _tracked_files() -> list[pathlib.Path]:
    res = subprocess.run(
        ["git", "ls-files", "-z"],
        cwd=ROOT,
        capture_output=True,
        encoding="utf-8",
        check=True,
    )
    return [ROOT / line for line in res.stdout.split("\0") if line]


def _iter_code_lines(lines: list[str]) -> list[tuple[int, str]]:
    """Yield (lineno, line) outside triple-quoted string literals."""
    out: list[tuple[int, str]] = []
    in_triple: str | None = None
    for idx, line in enumerate(lines, 1):
        if in_triple is not None:
            if in_triple in line:
                in_triple = None
            continue
        for delim in ('"""', "'''"):
            if delim in line:
                count = line.count(delim)
                if count % 2 == 1:
                    in_triple = delim
                break
        out.append((idx, line))
    return out


def main() -> int:
    errors: list[str] = []

    tracked_files = _tracked_files()
    gd_files = sorted(
        list((ROOT / "scripts").rglob("*.gd")) + list((ROOT / "tests").rglob("*.gd"))
    )
    for path in gd_files:
        rel = path.relative_to(ROOT).as_posix()
        is_script = rel.startswith("scripts/")

        if not path.with_suffix(".gd.uid").is_file():
            errors.append(f"{rel}: missing sibling {path.name}.uid")

        if not SNAKE_GD_RE.match(path.name):
            errors.append(f"{rel}: filename must be snake_case.gd")

        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError as exc:
            errors.append(f"{rel}: invalid UTF-8 ({exc})")
            continue

        lines = text.splitlines()

        if is_script:
            head = lines[:HEADER_LINES]
            has_header = any(l.startswith(("class_name ", "extends ")) for l in head)
            has_doc = any(l.startswith("##") and l[2:].strip() for l in head)
            if not (has_header and has_doc):
                errors.append(
                    f"{rel}: scripts/ files must start with class_name/extends and a ## purpose comment"
                )

        for lineno, line in _iter_code_lines(lines):
            stripped = line.lstrip()
            if not stripped or stripped.startswith(("#", "*")):
                continue
            if SPACE_INDENT_RE.match(line):
                errors.append(f"{rel}:{lineno}: use tabs, not leading spaces")
            if is_script and UNTYPED_FUNCTION.match(line):
                errors.append(f"{rel}:{lineno}: missing function return type")
            m_const = CONST_RE.match(line)
            if m_const and not UPPER_SNAKE_RE.match(m_const.group(1)):
                errors.append(
                    f"{rel}:{lineno}: const '{m_const.group(1)}' must be UPPER_SNAKE"
                )
            m_class = CLASS_RE.match(line)
            if m_class and not PASCAL_RE.match(m_class.group(1)):
                errors.append(
                    f"{rel}:{lineno}: class_name '{m_class.group(1)}' must be PascalCase"
                )

    models_dir = ROOT / "assets" / "models"
    if models_dir.exists():
        for glb in sorted(models_dir.rglob("*.glb")):
            if not glb.with_name(glb.name + ".import").is_file():
                rel = glb.relative_to(ROOT).as_posix()
                errors.append(f"{rel}: missing sibling {glb.name}.import")

    # Older approvals are individual PNGs. Only numbered directories use the five-view format.
    mockups = ROOT / "docs/art-direction/mockups"
    for folder in mockups.glob("*"):
        if folder.is_dir() and folder.name.isdecimal():
            for name in sorted(MOCKUP_FILES):
                if not (folder / name).is_file():
                    errors.append(f"mockup {folder.name}: missing {name}")

    for tracked in tracked_files:
        rel = tracked.relative_to(ROOT).as_posix()
        if SCRATCH_RE.search(rel):
            errors.append(f"{rel}: scratch screenshot or Python bytecode must not be tracked")

    doc_files = [path for path in tracked_files if path.suffix in {".md", ".mdc"}]
    for df in doc_files:
        rel = df.relative_to(ROOT).as_posix()
        try:
            text = df.read_text(encoding="utf-8")
        except UnicodeDecodeError as exc:
            errors.append(f"{rel}: invalid UTF-8 ({exc})")
            continue

        for m in LINK_RE.finditer(CODE_RE.sub("", text)):
            target = m.group(1).strip()
            if target.startswith(("http://", "https://", "mailto:")):
                continue
            resolved = (df.parent / target).resolve()
            if not resolved.exists():
                errors.append(f"{rel}: broken relative link '{target}'")

    if errors:
        print(f"lint_repo.py: {len(errors)} violation(s):", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print(
        f"lint_repo.py: OK ({len(gd_files)} .gd files, {len(doc_files)} docs checked)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
