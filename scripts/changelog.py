"""Read a changelog section or move Unreleased into a version heading."""

import argparse
from pathlib import Path
import re
import sys


def section(changelog, heading):
    headings = list(re.finditer(r"^## (.+)$", changelog, re.MULTILINE))
    matches = [index for index, match in enumerate(headings) if match[1] == heading]
    if len(matches) != 1:
        raise ValueError(f"Expected exactly one '## {heading}' heading in CHANGELOG.md.")
    index = matches[0]
    start = headings[index].end()
    end = headings[index + 1].start() if index + 1 < len(headings) else len(changelog)
    return start, end


def finalize(changelog, version):
    start, _ = section(changelog, "Unreleased")
    if re.search(rf"^## {re.escape(version)}$", changelog, re.MULTILINE):
        raise ValueError(f"'## {version}' already exists in CHANGELOG.md.")
    return changelog[:start] + f"\n\n## {version}" + changelog[start:]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("section", help="Exact level-two heading, such as Unreleased or 0.1.10")
    parser.add_argument("--finalize", type=Path, metavar="FILE", help="Version Unreleased in FILE")
    args = parser.parse_args()
    try:
        if args.finalize:
            text = args.finalize.read_text(encoding="utf-8")
            args.finalize.write_text(finalize(text, args.section), encoding="utf-8")
        else:
            text = sys.stdin.read()
            heading = "Unreleased" if re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+-beta\.[0-9]+", args.section) else args.section
            start, end = section(text, heading)
            print(text[start:end].strip())
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
