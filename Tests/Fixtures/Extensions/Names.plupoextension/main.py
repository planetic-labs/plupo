#!/usr/bin/env python3
import json, os, sys, uuid
from pathlib import Path

request = json.load(sys.stdin)
root = request["extensionPath"]
assert os.path.isabs(root) and os.path.samefile(root, os.path.dirname(__file__))
with open(os.path.join(root, "manifest.json"), encoding="utf-8") as manifest:
    spec = json.load(manifest)
    assert spec["entrypoint"] == os.path.basename(__file__)
uuid.UUID(request["operationId"])
print(json.dumps({"status":"progress","progress":0.64,"message":"Reading names"}), flush=True)
context = request["context"]
assert context["architecture"] in ("x86_64", "arm64")
assert context["locale"] and context["appVersion"]
assert all(n.isdigit() for n in context["systemVersion"].split("."))
item = request["items"][0]
uuid.UUID(item["id"])
assert item["name"] == os.path.basename(item["path"])
assert item["contentType"]
if spec["output"] == "files":
    profile = request["profile"]
    if profile["id"] == "default":
        assert request["settings"] == {"scale": 1.5}
    else:
        uuid.UUID(profile["id"])
        server = profile["name"]
        assert (request["settings"]["scale"], profile["destination"]) == {
            "Server 1": (3, "clipboard"), "Server 2": (4, "shelf")
        }[server]
        (Path(request["dataPath"]) / "profile").write_text(server)
    assert item["type"] == "text" and item["isTemporary"]
    result = Path(request["tempPath"]) / "output.txt"
    result.write_text(Path(item["path"]).read_text())
    print(json.dumps({"status": "success", "items": [{"type": "file", "path": str(result)}]}))
    sys.exit(0)
assert not item["isTemporary"]
data, temp = Path(request["dataPath"]), Path(request["tempPath"])
assert data.is_absolute() and temp.is_absolute() and data != temp
marker = data / "last"
if marker.exists():
    previous = Path(marker.read_text())
    assert previous != temp and not previous.exists()
marker.write_text(str(temp))
(temp / "scratch").write_text("tmp")
names = [os.path.basename(item["path"]) for item in request["items"]]
print(json.dumps({"status": "success", "items": [{"type": "text", "text": "\n".join(names)}]}))
