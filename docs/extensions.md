# Plupo Extensions API v1 (preview)

An extension is a local folder named `Example.plupoextension`. Start with a copy of
[Paths (shell)](https://github.com/planetic-labs/plupo-extensions/tree/main/extensions/Paths.plupoextension),
[Names (Python 3)](https://github.com/planetic-labs/plupo-extensions/tree/main/extensions/Names.plupoextension) or
[Count (Ruby)](https://github.com/planetic-labs/plupo-extensions/tree/main/extensions/Count.plupoextension).
Use a unique ID and folder name. The examples require the interpreter in the script's first line.
Plupo does not download runtimes or load your shell profile. Check the interpreter path on the target Mac.

## Install and test

1. Review the script. It runs outside Plupo's sandbox and may modify originals. Only run code you trust.
2. Keep the script executable (for example, `chmod +x main.py`). Put it beside `manifest.json`.
3. In **Preferences → Extensions**, use **Install Extension…** and select the whole folder. If macOS prevents copying, use **Open Scripts Folder…** and copy it there in Finder.
4. Enable the package. Right-click a matching selection and choose **Extensions**. Use the gear to narrow the filter and choose **Add to Shelf** (default), **Copy to Clipboard**, or **Discard** for extensions that return results.

To test from the [extensions repository](https://github.com/planetic-labs/plupo-extensions) root without installing, run

```sh
python3 -c 'import json, os; print(json.dumps({
    "apiVersion": 1,
    "extensionPath": os.path.abspath("extensions/Names.plupoextension"),
    "items": [{"type": "file", "path": "/tmp/hello world.txt"}]
}))' | extensions/Names.plupoextension/main.py
```

Expect a text result containing `hello world.txt`. A script with spaces or quotes in input paths must handle them as data. Use a JSON parser.

## Manifest

```json
{
  "apiVersion": 1,
  "minimumAppVersion": "0.2.1",
  "id": "org.example.names",
  "name": "File Names",
  "version": "1.0.0",
  "author": "Example",
  "description": "List the selected names.",
  "icon": "doc",
  "entrypoint": "main.py",
  "accepts": ["file", "folder"],
  "output": "text"
}
```

- **minimumAppVersion** is optional. Use three decimal components such as `0.2.1`, each up to eight digits with no leading zeroes. Plupo compares these numerically before installation and execution. Beta builds use the base version. An incompatible package already on disk remains removable.
- **author**, **description** and **icon** (an SF Symbol name) are optional. All other fields are required. The UTF-8 manifest must fit in 64 KiB.
- **id** is a stable reverse-domain identifier. Use letters, digits and hyphens in dot-separated components. Settings follow the ID. Duplicate packages sharing an ID are hidden until the conflict is resolved.
- **entrypoint** names one executable script at the package root with a shebang and a .sh, .bash, .zsh, .py or .rb suffix. Use plain ASCII letters, numbers, underscores, dots or hyphens. No symbolic links for the package, manifest or script. Resolve resources relative to the script, not the working directory.
- **accepts** contains one or more of `file`, `folder`, `text`, `link`, `image`, `pdf`. Every card must match at least one choice. `file` accepts all non-directory file cards. `pdf` and `image` also match by file type. A PDF or image on disk is still sent as a file. `text` means a text card.
- **output** is `none`, `text`, `files` or `items` (mixed text and files). This is a result contract, not a permission boundary.

## Extension settings

Declare up to 32 fields in the optional `settings` array in `manifest.json`. This example shows a fragment of a manifest.

```json
{
  "settings": [
    {"key":"apiKey","type":"password","label":"API Key","required":true},
    {"key":"language","type":"select","label":"Language","options":["English","German"],"default":"English"},
    {"key":"format","type":"boolean","label":"Keep formatting","default":true},
    {"key":"scale","type":"number","label":"Scale","default":1.5},
    {"key":"name","type":"string","label":"Name"},
    {"key":"notes","type":"multiline","label":"Notes"},
    {"key":"template","type":"file","label":"Template"},
    {"key":"destination","type":"directory","label":"Destination"}
  ]
}
```

Open the gear under **Preferences → Extensions → Installed**. Fields marked with an asterisk must be filled before saving or running the extension. Keep keys stable across updates. Each key must be unique, start with an ASCII letter and contain only ASCII letters, digits and underscores (64 characters maximum). Labels are limited to 128 characters.

Defaults must match the field type. Passwords and paths cannot have defaults. A select field needs 1–100 distinct nonempty string options of at most 256 characters each. Use a period for decimal input. File and directory pickers send absolute paths. Check the paths at runtime because files may move and access may change.

Read `request.get("settings", {})` in Python. Earlier builds including 0.2.1 Beta 1 omit this object. Handle missing required values before calling a service. Plupo omits blank optional fields, sends booleans (false by default) and numbers as JSON primitives, and sends other values as strings.

Plupo stores password fields in macOS Keychain and passes them in plain text to the script via standard input. Never log the full request, echo secrets in results or save them in the package. Ordinary fields use Plupo preferences. Removing saved data deletes both kinds of settings. After reinstalling with retained secrets, review and save the fields before running the extension.

## Action profiles

Starting in 0.2.1 Beta 2, one package can expose multiple named actions. Add a profile with **+** under **Preferences → Extensions → Installed**. The same action runs from the shelf menu and the pointer’s Quick Actions grid. The grid passes the dropped items directly. The menu passes the selected cards.

Plupo supplies the active profile’s settings, secrets and data directory on each invocation. Scripts can continue to read `settings` without managing profiles. New profiles start with manifest defaults and no copied secrets. The optional `profile` object provides a stable `id` (the string `default` or a UUID), a user-editable `name`, and the selected `destination` (`shelf`, `clipboard` or `discard`). Return the usual JSON response. Plupo routes it. Shared package files remain common to every profile. Separate storage does not sandbox scripts from one another.

## One invocation

Read one UTF-8 JSON object from standard input until EOF. No path arguments are supplied.

```json
{
  "apiVersion": 1,
  "settings": {},
  "operationId": "EE412BA2-E655-4C5F-AD96-29034BBA00D7",
  "profile": {"id":"default","name":"File Names","destination":"shelf"},
  "context": {
    "appVersion": "0.2.1",
    "locale": "en_US",
    "architecture": "arm64",
    "systemVersion": "26.0.0"
  },
  "extensionPath": "/example/Names.plupoextension",
  "dataPath": "/example/Extension Data/abc",
  "tempPath": "/example/imported/unique-run",
  "items": [{
    "id": "550E8400-E29B-41D4-A716-446655440000",
    "type": "file",
    "name": "hello world.txt",
    "path": "/tmp/hello world.txt",
    "contentType": "public.plain-text",
    "isTemporary": false
  }]
}
```

**context** reports the base Plupo version, current locale identifier, Plupo process architecture (`arm64` or `x86_64`) and macOS version.

**dataPath** is a writable Application Support directory per manifest ID and profile. It survives updates. When removing a package with saved data, users can uncheck **Also delete extension data** to keep that directory. Otherwise it moves to the Trash. The default profile retains its original path. Treat it as shared between concurrent invocations. Avoid storing secrets here.

**tempPath** is a fresh writable directory for each call. Plupo removes it when the call ends, including errors and timeouts. Returning a file inside it keeps that directory under the temporary import retention policy. Save important files elsewhere.

**extensionPath** is the absolute path of the installed package directory containing `manifest.json` and the entrypoint. Read it on each invocation. The working directory is unspecified. Ignore unknown JSON fields.

Local packages can include helper modules and resources. The public catalog currently accepts only the manifest and entrypoint. Keep dependencies you manage yourself outside the package if they must survive replacement.

- Python can import a sibling module with `from helpers import convert`. For resources use `Path(request["extensionPath"]) / "templates" / "report.txt"` with `from pathlib import Path`.
- Ruby can use `require_relative "helpers"`.
- Shell scripts can use `. "$(dirname "$0")/helpers.sh"`. Quote paths containing spaces.

The **id** identifies the shelf card. Two cards can refer to the same file. **name** is the last component of the supplied path. **contentType** is the macOS type identifier of that representation (fallback `public.data`). **isTemporary** flags Plupo exports, temporary imports and temporary archives. It does not grant write permission.

Each item has an absolute **path**. Files and folders refer to originals. Text, links and images are temporary exports (UTF-8 text, .webloc or text, and image bytes respectively). Do not rely on temporary paths remaining available after the invocation.

Use UTF-8 newline-delimited JSON on stdout. Write each object on a single line. Send zero or more progress events followed by exactly one success or error result and exit with code zero. Send logs to stderr.

Flush each progress line immediately. Both the fraction (0 to 1) and the message are optional. Omit the fraction for indeterminate work.

```json
{"status":"progress","progress":0.64,"message":"Uploading files…"}
```

Each request includes a unique UUID in `operationId`, including retries. Concurrent runs of the same profile share `dataPath`. Use the per-run `tempPath` for intermediate files and coordinate writes to shared data. Stopping a running extension stops waiting for its result. Retrying may repeat external changes.

```json
{"status":"success","items":[{"type":"text","text":"hello world.txt"}]}
```

Plupo routes the same response according to the user’s preference. Clipboard mode replaces the clipboard with plain text and file URLs in result order. Do not write to the clipboard yourself when returning results. Use an empty array for no results to leave the clipboard untouched. A file result is `{"type":"file","path":"/absolute/path/to/result.pdf"}`. Return existing regular files readable by Plupo. A path alone does not grant sandbox access. Invalid results reject the entire batch. Text must be nonempty. Returned cards follow normal shelf retention preferences.

To report an expected error, return this instead and exit zero. A nonzero exit reports an execution failure.

```json
{"status":"error","message":"Choose a readable PDF."}
```

Each direction is limited to 100 items and 1 MiB of JSON. Plupo stops waiting after 30 seconds. This does not guarantee termination or undo file changes. Progress events count toward the output limit and do not reset the timeout.

## Compatibility

API version 1 is independent of the app and extension versions. Ignore unknown optional fields on both sides. A required field, removal, rename, incompatible type or meaning change requires a new API version. Unknown API versions are rejected.

Only API v1 packages can be installed. To migrate a standalone script, add a manifest and adapt the script to read JSON from stdin and write a JSON reply instead of reading path arguments. Standalone Automator workflows are not supported as extensions.
