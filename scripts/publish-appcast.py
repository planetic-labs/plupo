#!/usr/bin/env python3
"""Build the Pages appcast from signed archives attached to published releases."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET


SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)
VERSION_TAG = re.compile(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-(alpha|beta|rc)\.(0|[1-9][0-9]*))?")
UPDATE_ASSETS = {"appcast.xml", "Plupo-update.zip"}


def sparkle(name):
    return f"{{{SPARKLE}}}{name}"


def selected_releases(releases):
    channels = {}
    stages = {"alpha": 0, "beta": 1, "rc": 2, None: 3}
    for release in releases:
        match = VERSION_TAG.fullmatch(release["tag_name"])
        if release["draft"] or not match:
            continue
        major, minor, patch, stage, revision = match.groups()
        preview = stage is not None
        if release["prerelease"] != preview:
            continue
        assets = {asset["name"] for asset in release["assets"]}
        if not UPDATE_ASSETS <= assets:
            continue
        version = (int(major), int(minor), int(patch), stages[stage], int(revision or 0))
        channel = "preview" if preview else "stable"
        if channel not in channels or version > channels[channel][0]:
            channels[channel] = version, release
    return {channel: release for channel, (_, release) in channels.items()}


def release_item(repository, release, channel, data):
    tag = release["tag_name"]
    root = ET.fromstring(data)
    items = root.findall("./channel/item")
    if len(items) != 1:
        raise ValueError(f"{tag}: expected one release item in the published appcast")
    item = items[0]
    enclosure = item.find("enclosure")
    expected = f"https://github.com/{repository}/releases/download/{tag}/Plupo-update.zip"
    archive = next(asset for asset in release["assets"] if asset["name"] == "Plupo-update.zip")
    if (
        enclosure is None or enclosure.get("url") != expected
        or enclosure.get("length") != str(archive["size"])
        or not enclosure.get(sparkle("edSignature"))
        or not item.findtext(sparkle("version"))
    ):
        raise ValueError(f"{tag}: appcast does not describe the published signed ZIP")
    if item.findtext(sparkle("shortVersionString")) != tag[1:]:
        raise ValueError(f"{tag}: appcast version does not match the release tag")
    for previous in item.findall(sparkle("channel")):
        item.remove(previous)
    if channel == "preview":
        ET.SubElement(item, sparkle("channel")).text = channel
    return item


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preview-entry", action="store_true")
    parser.add_argument("repository")
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    if args.preview_entry:
        version = args.repository
        tree = ET.parse(args.destination)
        item = tree.find("./channel/item")
        if item.findtext(sparkle("version")) != version.replace("-beta.", "b"):
            raise ValueError("Unexpected Sparkle preview build")
        display = item.find(sparkle("shortVersionString"))
        if display is None:
            display = ET.SubElement(item, sparkle("shortVersionString"))
        display.text = version
        ET.SubElement(item, sparkle("channel")).text = "preview"
        tree.write(args.destination, encoding="utf-8", xml_declaration=True)
        return
    response = subprocess.check_output(
        ["gh", "api", f"repos/{args.repository}/releases?per_page=100", "--paginate", "--slurp"]
    )
    releases = (release for page in json.loads(response) for release in page)
    rss = ET.Element("rss", {"version": "2.0"})
    feed = ET.SubElement(rss, "channel")
    ET.SubElement(feed, "title").text = "Plupo Updates"
    for channel, release in sorted(selected_releases(releases).items()):
        data = subprocess.check_output([
            "gh", "release", "download", release["tag_name"], "--repo", args.repository,
            "--pattern", "appcast.xml", "--output", "-",
        ])
        feed.append(release_item(args.repository, release, channel, data))
    ET.indent(rss)
    ET.ElementTree(rss).write(args.destination, encoding="utf-8", xml_declaration=True)


if __name__ == "__main__":
    main()
