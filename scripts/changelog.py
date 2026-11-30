"""Read a changelog section or move Unreleased into a version heading."""

import argparse
from pathlib import Path
import re
import sys


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("section", help="Exact level-two heading, such as Unreleased or 0.1.10")
parser.add_argument("--finalize", type=Path, metavar="FILE", help="Version Unreleased in FILE")
args = parser.parse_args()

path = args.finalize
changelog = path.read_text(encoding="utf-8") if path else sys.stdin.read()
sections = list(re.finditer(r"^## (.+)$", changelog, re.MULTILINE))
heading = "Unreleased" if path else args.section
matches = [index for index, match in enumerate(sections) if match[1] == heading]
if len(matches) != 1:
    parser.exit(1, f"Expected exactly one '## {heading}' heading in CHANGELOG.md.\n")

index = matches[0]
section = sections[index]
end = sections[index + 1].start() if index + 1 < len(sections) else len(changelog)
notes = changelog[section.end():end].strip()
if path:
    if any(match[1] == args.section for match in sections):
        parser.exit(1, f"'## {args.section}' already exists in CHANGELOG.md.\n")
    updated = changelog[:section.end()] + f"\n\n## {args.section}" + changelog[section.end():]
    path.write_text(updated, encoding="utf-8")
else:
    print(notes)
