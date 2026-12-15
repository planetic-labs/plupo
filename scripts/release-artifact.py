"""Write and verify Plupo's release artifact metadata."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys


DMG = "Plupo-universal.dmg"
CHECKSUM = "SHA256SUMS.txt"
METADATA = "BUILD-METADATA.json"
UPDATE_FILES = {"Plupo-update.zip", "appcast.xml"}
WORKFLOW = ".github/workflows/build.yml"


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def validate_bundles(app, version):
    bundles = [
        (app, "Plupo"),
        (app / "Contents/PlugIns/PlupoShare.appex", "PlupoShare"),
    ]
    for bundle, executable in bundles:
        with (bundle / "Contents/Info.plist").open("rb") as stream:
            info = plistlib.load(stream)
        build = version.replace("-beta.", "b")
        if info.get("CFBundleShortVersionString") != version.split("-")[0] or info.get("CFBundleVersion") != build:
            raise ValueError(f"{bundle.name} does not have version {version} (build {build})")
        if info.get("CFBundleExecutable") != executable:
            raise ValueError(f"Unexpected executable in {bundle.name}")
        binary = bundle / "Contents/MacOS" / executable
        architectures = subprocess.check_output(["lipo", "-archs", str(binary)], text=True).split()
        if sorted(architectures) != ["arm64", "x86_64"]:
            raise ValueError(f"{bundle.name} is not universal: {architectures}")


def expected_metadata(repository, ref, sha, version, run_id, attempt, checksum):
    return {
        "repository": repository, "ref": ref, "commit": sha, "version": version,
        "run_id": run_id, "attempt": attempt, "sha256": checksum,
    }


def update_digests(directory):
    present = {name for name in UPDATE_FILES if (directory / name).exists()}
    if not present:
        return {}
    if present != UPDATE_FILES:
        raise ValueError("Sparkle releases must contain both the appcast and the update ZIP")
    return {"sparkle": {name: digest(directory / name) for name in sorted(present)}}


def verify(directory, repository, tag, sha, run_id, attempt):
    files = list(directory.iterdir())
    names = {file.name for file in files}
    mandatory = {DMG, CHECKSUM, METADATA}
    if names not in (mandatory, mandatory | UPDATE_FILES) or any(
        file.is_symlink() or not file.is_file() for file in files
    ):
        raise ValueError("Artifact must contain exactly the DMG, checksum and build metadata")
    checksum = digest(directory / DMG)
    if (directory / CHECKSUM).read_bytes() != f"{checksum}  {DMG}\n".encode("ascii"):
        raise ValueError("Artifact checksum must name and match the expected DMG")
    actual = json.loads((directory / METADATA).read_text(encoding="utf-8"))
    expected = expected_metadata(repository, f"refs/tags/{tag}", sha, tag[1:], run_id, attempt, checksum)
    expected.update(update_digests(directory))
    if actual != expected:
        raise ValueError("DMG metadata does not match the release repository, tag, commit, version or run")


def github(path, *, paginate=False):
    args = ["gh", "api", path]
    if paginate:
        args += ["--paginate", "--slurp"]
    return json.loads(subprocess.check_output(args, text=True))


def eligible_run(run, repository, tag, sha):
    return (
        run.get("head_sha") == sha and run.get("head_branch") == tag
        and run.get("path") == WORKFLOW and run.get("event") == "push"
        and run.get("repository", {}).get("full_name") == repository
        and run.get("head_repository", {}).get("full_name") == repository
    )


def successful_package_job(job, sha):
    if job.get("name") != "Build Universal DMG" or job.get("conclusion") != "success" or job.get("head_sha") != sha:
        return False
    steps = {step["name"]: step.get("conclusion") for step in job.get("steps", [])}
    return steps.get("Build and package") == steps.get("Save DMG and checksum") == "success"


def source_attempt(repository, tag, sha, run_id):
    endpoint = f"repos/{repository}/actions/runs/{run_id}"
    run = github(endpoint)
    if not eligible_run(run, repository, tag, sha):
        raise ValueError("Artifact source must be a push of this tag in the repository release workflow")
    for attempt in range(run["run_attempt"], 0, -1):
        pages = github(f"{endpoint}/attempts/{attempt}/jobs", paginate=True)
        if any(successful_package_job(job, sha) for page in pages for job in page["jobs"]):
            return attempt
    raise ValueError("No successful package and upload job for this tag and commit")


def release_version(tag):
    if re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+-beta\.[1-9][0-9]{0,2}", tag):
        return release_version(tag.split("-")[0])
    if re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        return tuple(map(int, tag[1:].split(".")))
    return None


def latest_flag(tag, releases):
    if "-beta." in tag:
        return "--prerelease"
    version = release_version(tag)
    for release in releases:
        existing = release_version(release["tag_name"])
        if not release["draft"] and not release["prerelease"] and existing and existing > version:
            return "--latest=false"
    return "--latest"


def previous_published_tag(tag, releases, ancestors):
    version = release_version(tag)
    ancestor_tags = set(ancestors)
    candidates = [
        (release_version(release["tag_name"]), release["tag_name"])
        for release in releases
        if not release["draft"] and not release["prerelease"] and release["tag_name"] in ancestor_tags
    ]
    return max(((value, name) for value, name in candidates if value is not None and value < version),
               default=((), ""))[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    bundle = sub.add_parser("bundle")
    bundle.add_argument("app", type=Path)
    bundle.add_argument("version")
    record = sub.add_parser("record")
    record.add_argument("directory", type=Path)
    record.add_argument("version")
    for command in ("source", "verify"):
        command_parser = sub.add_parser(command)
        command_parser.add_argument("repository")
        command_parser.add_argument("tag")
        command_parser.add_argument("sha")
        command_parser.add_argument("run_id")
        if command == "verify":
            command_parser.add_argument("attempt")
            command_parser.add_argument("directory", type=Path)
    for command in ("latest", "previous"):
        release = sub.add_parser(command)
        release.add_argument("repository")
        release.add_argument("tag")
    args = parser.parse_args()
    if hasattr(args, "tag") and release_version(args.tag) is None:
        parser.error("Expected a version tag such as v0.1.12")
    if hasattr(args, "run_id") and not args.run_id.isdecimal():
        parser.error("Expected a numeric build run ID")
    if args.command == "bundle":
        validate_bundles(args.app, args.version)
    elif args.command == "record":
        sha = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
        ref = os.getenv("GITHUB_REF", "")
        if ref.startswith("refs/tags/") and ref != f"refs/tags/v{args.version}":
            raise ValueError("The tag and packaged version differ")
        checksum = digest(args.directory / DMG)
        data = expected_metadata(os.getenv("GITHUB_REPOSITORY", ""), ref, sha, args.version,
                                 os.getenv("GITHUB_RUN_ID", ""), os.getenv("GITHUB_RUN_ATTEMPT", ""), checksum)
        data.update(update_digests(args.directory))
        (args.directory / CHECKSUM).write_text(f"{checksum}  {DMG}\n", encoding="ascii")
        (args.directory / METADATA).write_text(json.dumps(data, sort_keys=True) + "\n", encoding="utf-8")
    elif args.command == "source":
        print(source_attempt(args.repository, args.tag, args.sha, args.run_id))
    elif args.command == "verify":
        verify(args.directory, args.repository, args.tag, args.sha, args.run_id, args.attempt)
    else:
        pages = github(f"repos/{args.repository}/releases", paginate=True)
        releases = (release for page in pages for release in page)
        if args.command == "previous":
            ancestors = subprocess.check_output(["git", "tag", "--merged", args.tag], text=True).splitlines()
            print(previous_published_tag(args.tag, releases, ancestors))
        else:
            print(latest_flag(args.tag, releases))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Release artifact verification failed: {error}")
