#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright The HeimdallOS Authors.
"""Checks that every skill can be loaded by Claude Code.

Each skills/<name>/SKILL.md must start with YAML front matter that has a
name equal to the directory name (lowercase letters, digits and hyphens)
and a description of at most 1024 characters. The first line after the
front matter is the Apache-2.0 SPDX comment, and the README must list every
skill. The script prints every problem it finds and exits with 1 if
there is any.
"""

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
NAME = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
FRONT_MATTER = re.compile(r"\A---\n(.*?)\n---\n", re.DOTALL)
SPDX = "<!-- SPDX-License-Identifier: Apache-2.0 -->"


def front_matter(text: str) -> dict[str, str]:
    """Parses the simple "key: value" front matter that skills use."""
    match = FRONT_MATTER.match(text)
    if not match:
        return {}
    fields = {}
    for line in match.group(1).splitlines():
        key, sep, value = line.partition(":")
        if sep:
            fields[key.strip()] = value.strip()
    return fields


def check() -> list[str]:
    problems = []
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    skill_dirs = sorted(p for p in (ROOT / "skills").iterdir() if p.is_dir())
    if not skill_dirs:
        problems.append("skills/: no skills found")

    for directory in skill_dirs:
        path = directory / "SKILL.md"
        where = path.relative_to(ROOT)
        if not path.exists():
            problems.append(f"{where}: file is missing")
            continue

        text = path.read_text(encoding="utf-8")
        fields = front_matter(text)
        name, description = fields.get("name", ""), fields.get("description", "")
        if not fields:
            problems.append(f"{where}: no front matter between '---' lines at the top")
        if name != directory.name:
            problems.append(f"{where}: name is '{name}', expected the directory name '{directory.name}'")
        if not NAME.match(name):
            problems.append(f"{where}: name '{name}' may contain only lowercase letters, digits and hyphens")
        if not description:
            problems.append(f"{where}: description is missing; it tells the agent when to use the skill")
        elif len(description) > 1024:
            problems.append(f"{where}: description has {len(description)} characters, the limit is 1024")
        match = FRONT_MATTER.match(text)
        body = text[match.end():] if match else text
        if SPDX not in body.lstrip().splitlines()[:1]:
            problems.append(f"{where}: put '{SPDX}' on the first line after the front matter")
        if f"skills/{directory.name}/" not in readme:
            problems.append(f"README.md: skill '{directory.name}' is not listed")

    return problems


def main() -> int:
    problems = check()
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        return 1
    print("All skills have valid front matter and a license header, and are listed in the README.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
