"""Plan a release and install the two validated release files together."""

import os
from pathlib import Path
import re
import stat
import sys
import tempfile

from changelog import finalize

PROJECT = Path("Plupo.xcodeproj/project.pbxproj")
CHANGELOG = Path("CHANGELOG.md")
VERSION_FIELD = re.compile(r"(\bMARKETING_VERSION\s*=\s*)([^;\r\n]*?)(\s*;)")
VERSION = r"(?:0|[1-9][0-9]*)"


def parts(value):
    numbers = tuple(map(int, value.split(".")))
    return numbers + (0,) * (3 - len(numbers))


def project_version(project):
    fields = VERSION_FIELD.findall(project)
    versions = {value for _, value, _ in fields}
    assignments = re.findall(r"\bMARKETING_VERSION\s*=", project)
    if len(fields) != len(assignments) or len(versions) != 1:
        raise ValueError("Xcode marketing versions are missing or inconsistent.")
    current = versions.pop()
    if not re.fullmatch(rf"{VERSION}\.{VERSION}(?:\.{VERSION})?", current):
        raise ValueError("Xcode marketing versions are invalid.")
    return current


def plan(project, explicit, tags):
    current = project_version(project)
    releases = [(tag, parts(tag[1:])) for tag in tags if re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag)]
    if not explicit:
        major, minor, patch = max([parts(current), *(value for _, value in releases)])
        explicit = f"{major}.{minor}.{patch + 1}"
    base, _, beta = explicit.partition("-beta.")
    target = parts(base)
    if beta:
        for tag in tags:
            match = re.fullmatch(r"v([0-9]+\.[0-9]+\.[0-9]+)-beta\.([0-9]+)", tag)
            if match and (target, int(beta)) <= (parts(match[1]), int(match[2])):
                raise ValueError(f"version must be newer than existing tag {tag}.")
    if target < parts(current):
        raise ValueError(f"{explicit} is older than the project version {current}.")
    for tag, value in releases:
        if target <= value:
            raise ValueError(f"version must be newer than existing tag {tag}.")
    return current, explicit


def prepare(project, changelog, version):
    project_version(project)
    if not re.fullmatch(rf"{VERSION}\.{VERSION}\.{VERSION}", version):
        raise ValueError("Provide a version in MAJOR.MINOR.PATCH form.")
    updated = VERSION_FIELD.sub(lambda match: f"{match[1]}{version}{match[3]}", project)
    return updated, finalize(changelog, version)


def staged(path, contents):
    mode = stat.S_IMODE(path.stat().st_mode)
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".plupo-release-", delete=False) as handle:
        temporary = Path(handle.name)
        try:
            os.fchmod(handle.fileno(), mode)
            handle.write(contents)
        except BaseException:
            temporary.unlink(missing_ok=True)
            raise
    return temporary


def apply(version):
    originals = {path: path.read_bytes() for path in (PROJECT, CHANGELOG)}
    updated = dict(zip(originals, prepare(*(data.decode("utf-8") for data in originals.values()), version)))
    replacements = {}
    backups = {}
    installed = []
    try:
        for path, content in updated.items():
            replacements[path] = staged(path, content.encode("utf-8"))
            backups[path] = staged(path, originals[path])
        for path, replacement in replacements.items():
            if path.read_bytes() != originals[path]:
                raise ValueError(f"{path} changed while preparing the release.")
            os.replace(replacement, path)
            installed.append(path)
    except BaseException:
        for path in reversed(installed):
            backup = backups[path]
            try:
                if path.read_bytes() == updated[path].encode("utf-8"):
                    os.replace(backup, path)
                else:
                    backups.pop(path)
                    print(f"Preserved the concurrent edit to {path}. Original saved at {backup}.", file=sys.stderr)
            except OSError:
                backups.pop(path)
                print(f"Could not restore {path}. Original saved at {backup}.", file=sys.stderr)
        raise
    finally:
        for temporary in (*replacements.values(), *backups.values()):
            temporary.unlink(missing_ok=True)


def main():
    command, version = sys.argv[1:]
    if command == "plan":
        tags = os.environ.get("RELEASE_LOCAL_TAGS", "").splitlines()
        tags += [line.split("refs/tags/", 1)[1] for line in os.environ.get("RELEASE_REMOTE_REFS", "").splitlines()
                 if "\trefs/tags/" in line]
        current, version = plan(PROJECT.read_text(encoding="utf-8"), version, tags)
        print(version)
        print(f"Release plan: project {current} → {version}; publish v{version}.")
    elif command == "apply":
        apply(version)
    else:
        raise ValueError(f"Unknown command {command}.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as error:
        sys.exit(f"Release stopped: {error}")
