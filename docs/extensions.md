# Plupo Extensions API (preview)

An extension is a local folder named `Example.plupoextension`. Start with a copy of
[Paths (shell)](https://github.com/planetic-labs/plupo-extensions/tree/main/extensions/Paths.plupoextension),
[Names (Python 3)](https://github.com/planetic-labs/plupo-extensions/tree/main/extensions/Names.plupoextension) or
[Count (Ruby)](https://github.com/planetic-labs/plupo-extensions/tree/main/extensions/Count.plupoextension).
Use a unique ID and folder name. The examples require the interpreter in the script's first line.
Plupo does not download runtimes or load your shell profile. Check the interpreter path on the target Mac.

## The contract in one minute

1. **Declare** the selection filter, result types and optional settings in `manifest.json`.
2. **Read** one JSON request from stdin. Process `items` in order. Settings and paths belong to this invocation.
3. **Write** optional progress lines and one final result to stdout. Exit with code zero. Keep diagnostics on stderr.
4. **Let Plupo deliver** the result. The active profile chooses the shelf, clipboard or discard.

Here is a complete `main.py` for the manifest below.

```python
#!/usr/bin/env python3
import json
import sys

request = json.load(sys.stdin)
names = [item["name"] for item in request["items"]]
print(json.dumps({"status": "success", "items": [
    {"type": "text", "text": "\n".join(names)}
]}))
```

## Install and test

1. Review the script. It runs outside Plupo's sandbox and may modify originals. Only run code you trust.
2. Keep the script executable (for example, `chmod +x main.py`). Put it beside `manifest.json`.
3. In **Preferences → Extensions**, use **Install Extension…** and select the whole folder. If macOS prevents copying, use **Open Scripts Folder…** and copy it there in Finder, then choose that copy with **Install Extension…**.
4. Enable the package. Right-click a matching selection and choose **Extensions**. Use the gear to narrow the filter and choose **Add to Shelf** (default), **Copy to Clipboard**, or **Discard** for extensions that return results.

Plupo checks the installed folder, manifest and entrypoint (up to 1 MiB) before sharing settings. Changes outside Plupo require removal and reinstallation. The catalog only updates packages installed from the catalog. Review any local helper modules separately. If data cleanup fails after removal, retry it in Extensions before reinstalling.

### Test without installation

Run these commands from the [Plupo app source tree](https://github.com/planetic-labs/plupo) on macOS with Xcode. Adjust the package path as needed. The first command checks the manifest and entrypoint without running the script. The second runs the script against real files using Plupo’s request builder and response validator.

```sh
scripts/test-extension.sh ../plupo-extensions/extensions/Names.plupoextension
scripts/test-extension.sh ../plupo-extensions/extensions/Names.plupoextension --run README.md CHANGELOG.md
```

After `--run` you can mix paths, `--text 'example'` and `--link 'https://example.org/'` when the manifest accepts those inputs. The tool shows progress and result titles. It uses a fresh data directory and test settings, removes outputs in temporary storage on exit and skips delivery to the real clipboard or shelf. **The script still runs with your permissions.** Use disposable inputs and test credentials only.

For custom settings set `PLUPO_TEST_SETTINGS` to the path of a local JSON file containing string edits, for example `{"scale":"1.5","active":"true"}`. Plupo converts them according to the declared field types. `PLUPO_TEST_VERSION` overrides the project version for testing a minimum-version requirement.

## JSON schemas

Validate [manifest.json](https://planetic-labs.github.io/plupo-extensions/schema/manifest.json) before installing. Use [request.json](https://planetic-labs.github.io/plupo-extensions/schema/request.json) for one stdin request and [response.json](https://planetic-labs.github.io/plupo-extensions/schema/response.json) for each stdout line. The schemas describe the wire format. Plupo additionally checks stream order, byte limits, declared result types and file access.

## Manifest

```json
{
  "$schema": "https://planetic-labs.github.io/plupo-extensions/schema/manifest.json",
  "id": "org.example.names",
  "name": "File Names",
  "version": "1.0.0",
  "author": "Example",
  "homepage": "https://example.org/names",
  "repository": "https://example.org/source/names",
  "license": "MIT",
  "description": "List the selected names.",
  "icon": "doc",
  "requires": {"plupo": "0.2.1"},
  "execution": {"entrypoint": "main.py", "timeout": 30},
  "input": {"types": ["file", "folder"], "minItems": 1, "maxItems": 50},
  "output": {"types": ["text"], "destination": "shelf"}
}
```

Required fields are `id`, `name`, `version`, `execution.entrypoint`, `input.types` and `output.types`. The optional `$schema` URL enables completion and validation in compatible editors. Plupo validates locally without fetching the schema. Unknown manifest keys are rejected. The app and catalog also check relationships between fields, such as unique setting keys, ordered bounds and defaults within bounds.

- **version** is your package version in `MAJOR.MINOR.PATCH` format. Use three decimal components with at most eight digits each and no leading zeroes.
- **output.destination** is optional. Choose `shelf` (default), `clipboard` or `discard`. A saved profile choice takes priority. For empty `output.types` omit this field or use `discard`.
- **requires.plupo** is optional. Use three decimal components such as `0.2.1`, each up to eight digits with no leading zeroes. Plupo compares these numerically before installation and execution. Beta builds use the base version. An incompatible package already on disk remains removable.
- **homepage** and **repository** accept optional HTTP or HTTPS links without credentials. Use **license** for a license identifier such as MIT.
- **author**, **description** and **icon** (an SF Symbol name) are optional. The UTF-8 manifest must fit in 64 KiB.
- **id** is a stable reverse-domain identifier. Use letters, digits and hyphens in dot-separated components. Settings follow the ID. Duplicate packages sharing an ID are hidden until the conflict is resolved.
- **execution.entrypoint** names one executable script at the package root with a shebang and a .sh, .bash, .zsh, .py or .rb suffix. Use plain ASCII letters, numbers, underscores, dots or hyphens. No symbolic links for the package, manifest or script. Resolve resources relative to the script, not the working directory.
- **input.types** contains one or more distinct filters from `file`, `folder`, `text`, `link`, `image`, `pdf`. Every card must match at least one choice. `file` accepts all non-directory file cards. `pdf` and `image` also match by file type. A PDF or image on disk is still sent as a file. `text` means a text card.
- **input.minItems** and **input.maxItems** set inclusive selection limits. Defaults are 1 and 100. Both must be in that range.
- **execution.timeout** sets the wait in whole seconds from 1 to 3600, default 30.
- **output.types** lists distinct result types from `text`, `file` and `link`. Use `[]` for an action with no results. Declaring types does not restrict script permissions.

## Extension settings

Declare up to 32 fields in the optional `settings` array in `manifest.json`. This example shows a fragment of a manifest.

```json
{
  "settings": [
    {"key":"apiKey","type":"password","label":"API Key","required":true},
    {"key":"language","type":"select","label":"Language","options":["English","German"],"default":"English"},
    {"key":"format","type":"boolean","label":"Keep formatting","default":true},
    {"key":"scale","type":"number","label":"Scale","default":1.5,"min":1,"max":5,"placeholder":"1–5","description":"Image scale factor."},
    {"key":"name","type":"string","label":"Name"},
    {"key":"notes","type":"multiline","label":"Notes"},
    {"key":"template","type":"file","label":"Template"},
    {"key":"destination","type":"directory","label":"Destination"}
  ]
}
```

Open the gear under **Preferences → Extensions → Installed**. Fields marked with an asterisk must be filled before saving or running the extension. Keep keys stable across updates. Each key must be unique, start with an ASCII letter and contain only ASCII letters, digits and underscores (64 characters maximum). Labels are limited to 128 characters.

Every field may include a `description` (up to 512 characters). String, password, multiline and number fields support a `placeholder` (up to 128 characters). Numbers accept inclusive `min` and `max` bounds. Defaults must match the field type. Passwords and paths cannot have defaults. A select field needs 1–100 distinct nonempty string options of at most 256 characters each. Use a period for decimal input. File and directory pickers send absolute paths. Check the paths at runtime because files may move and access may change.

Read `request["settings"]` in Python. Plupo always supplies an object, even if it is empty. Handle missing required values before calling a service. Plupo omits blank optional fields, sends booleans (false by default) and numbers as JSON primitives, and sends other values as strings.

Plupo stores password fields in macOS Keychain and passes them in plain text to the script via standard input. Never log the full request, echo secrets in results or save them in the package. Ordinary fields use Plupo preferences. Removing saved data deletes both kinds of settings. After reinstalling with retained secrets, review and save the fields before running the extension.

## Translations

Keep English text in the base manifest. Add an optional `localizations` object keyed by language tags such as `fr`, `fr-CA` or `zh-Hant`. The following fragment translates fields from the settings example above.

```json
{
  "localizations": {
    "fr": {
      "name": "Noms de fichiers",
      "description": "Afficher les noms des fichiers sélectionnés.",
      "settings": {
        "scale": {"label": "Échelle", "placeholder": "1 à 5", "description": "Facteur de mise à l’échelle."},
        "language": {"label": "Langue", "options": {"English": "Anglais", "German": "Allemand"}}
      }
    },
    "fr-CA": {"settings": {"scale": {"placeholder": "De 1 à 5"}}}
  }
}
```

Plupo uses the first preferred macOS language for extensions. It looks up each string independently, trying the full tag, its parent tags and finally the base manifest. Custom names and descriptions take precedence. Translate display text only. Setting keys and option values stay unchanged. For example, selecting **Allemand** sends `German` to the script. Use `environment.language` to translate script messages and results yourself.

## Actions and run parameters

A single command can declare `parameters` at the top level. For multiple commands, declare `actions` instead and put each command’s parameters inside it. Commands share the script, profile settings, credentials and data directory. Each command inherits individual input and output fields. An explicit types array replaces the whole list. Selection limits must still be valid after inheritance. Set a command’s `timeout` to override `execution.timeout` for that command (1–3600 seconds).

If the output list is empty, the result is discarded. When a command adds results to a package with no output, it defaults to the shelf. Otherwise the saved command preference takes priority, followed by the command destination, the package destination and finally the shelf.

```json
{
  "id": "org.example.names",
  "name": "Name Tools",
  "version": "1.0.0",
  "execution": {"entrypoint": "main.py"},
  "input": {"types": ["file", "folder"]},
  "output": {"types": ["text"]},
  "actions": [
    {
      "id": "join",
      "name": "Join Names",
      "parameters": [
        {"key": "separator", "type": "string", "label": "Separator", "default": ", ", "required": true}
      ]
    },
    {"id": "count", "name": "Count Names", "timeout": 10, "input": {"maxItems": 50}, "output": {"destination": "clipboard"}}
  ]
}
```

```python
#!/usr/bin/env python3
import json, sys

request = json.load(sys.stdin)
names = [item["name"] for item in request["items"]]
action = request["operation"]["actionId"]
if action == "join":
    result = request["parameters"]["separator"].join(names)
elif action == "count":
    result = str(len(names))
else:
    print(json.dumps({"status": "error", "message": "Unknown action.", "retryable": False}))
    sys.exit(0)
print(json.dumps({"status": "success", "items": [{"type": "text", "text": result}]}))
```

Declare 1–32 commands with unique, stable IDs starting with an ASCII letter followed by letters, digits, underscores or hyphens (64 characters total). Without `actions`, the ID is `default`. A command may also supply an `icon` and `description`. Configure visibility, pinning and destination for each command in the profile editor.

Parameters use the same field types and validation as settings. Plupo prompts on each run, including retries, if any parameters are declared. Cancel stops the operation before the script starts. Plupo never saves the answers. Blank optional values are omitted. Use `localizations.fr.parameters` for a single command or `localizations.fr.actions.join` with `name`, `description` and `parameters` for the example above.

For command-line tests set `PLUPO_TEST_ACTION=join`. Set `PLUPO_TEST_PARAMETERS` to the path of a JSON file with string edits such as `{"separator":" / "}`. The test tool applies defaults without showing a dialog.

## Action profiles

One package can expose multiple named actions. Add a profile with **+** under **Preferences → Extensions → Installed**. The same action runs from the shelf menu and the pointer’s Quick Actions grid. The grid passes the dropped items directly. The menu passes the selected cards.

Plupo supplies the active profile’s settings, secrets and data directory on each invocation. Scripts can continue to read `settings` without managing profiles. New profiles start with manifest defaults and no copied secrets. The `profile` object provides a stable `id` (the string `default` or a UUID), a user-editable `name`, and the selected `destination` (`shelf`, `clipboard` or `discard`). Return the usual JSON response. Plupo routes it. Shared package files remain common to every profile. Separate storage does not sandbox scripts from one another.

## One invocation

Read one UTF-8 JSON object from standard input until EOF. No path arguments are supplied.

```json
{
  "extension": {"id":"org.example.names","version":"1.0.0"},
  "operation": {"id":"EE412BA2-E655-4C5F-AD96-29034BBA00D7","source":"shelf","actionId":"default"},
  "settings": {},
  "parameters": {},
  "profile": {"id":"default","name":"File Names","destination":"shelf"},
  "environment": {
    "appVersion": "0.2.1",
    "locale": "en_US",
    "language": "en-US",
    "architecture": "arm64",
    "systemVersion": "26.0.0"
  },
  "paths": {
    "extension": "/example/Names.plupoextension",
    "data": "/example/Extension Data/abc",
    "temp": "/example/imported/unique-run",
    "running": "/example/imported/unique-run/.plupo-running"
  },
  "items": [{
    "id": "550E8400-E29B-41D4-A716-446655440000",
    "type": "file",
    "name": "hello world.txt",
    "sizeBytes": 123,
    "path": "/tmp/hello world.txt",
    "contentType": "public.plain-text",
    "isTemporary": false
  }]
}
```

`extension.id` and `extension.version` come from the manifest. `operation.id` identifies a single attempt. `operation.source` is `shelf` for selected cards or `quickAction` for a pointer drop. Retrying creates a new UUID. `profile.id` identifies the configuration across attempts.

**environment** reports the base Plupo version, current locale identifier, Plupo process architecture (`arm64` or `x86_64`) and macOS version.

**paths.data** is a writable Application Support directory per manifest ID and profile. It survives updates. When removing a package with saved data, users can uncheck **Also delete extension data** to keep that directory. Otherwise it moves to the Trash. The default profile retains its original path. Treat it as shared between concurrent invocations. Avoid storing secrets here.

**paths.running** points to a marker owned by Plupo. Check that it exists before making external changes and between chunks of long tasks. Exit promptly when it disappears. Plupo removes it on cancellation, timeout or completion. Leave the marker untouched and set timeouts on blocking calls. Stopping cannot undo completed work or forcibly terminate a script that ignores cancellation.

**paths.temp** is a fresh writable directory for each call. Plupo removes it when the call ends, including errors and timeouts. Returning a file inside it keeps that directory under the temporary import retention policy. Save important files elsewhere.

**paths.extension** is the absolute path of the installed package directory containing `manifest.json` and the entrypoint. Read it on each invocation. The working directory is unspecified. Ignore unknown request fields. Emit only the documented response fields for each event and item type. Omit unused properties instead of sending null.

Local packages can include helper modules and resources. The public catalog currently accepts only the manifest and entrypoint. Keep dependencies you manage yourself outside the package if they must survive replacement.

- Python can import a sibling module with `from helpers import convert`. For resources use `Path(request["paths"]["extension"]) / "templates" / "report.txt"` with `from pathlib import Path`.
- Ruby can use `require_relative "helpers"`.
- Shell scripts can use `. "$(dirname "$0")/helpers.sh"`. Quote paths containing spaces.

The **id** identifies the shelf card. Two cards can refer to the same file. **name** is the last component of the supplied path. **contentType** is the macOS type identifier of that representation (fallback `public.data`). **isTemporary** flags Plupo exports, temporary imports and temporary archives. It does not grant write permission.

### Input cards

Each input includes an absolute `path`. `sizeBytes` is the representation size when known and is omitted for folders. An input filter and the representation you receive have different roles.

| `items[].type` | Representation | Convenience fields |
| --- | --- | --- |
| `file` | File on disk, including PDFs and image files | Check `contentType` to identify the format. |
| `folder` | Original directory | No recursive listing. |
| `image` | Exported image bytes from an image card | Read the file at `path`. |
| `text` | UTF-8 text file | `text` when the complete text fits the remaining 64 KiB inline budget shared across the request. Otherwise read `path`. |
| `link` | Web location file or plain text export | `url` contains the complete address. Treat it as data. |

`pdf` is a selection filter only. Do not rely on temporary paths remaining available after the invocation.

## Result stream

Use UTF-8 newline-delimited JSON on stdout. Write each object on a single line. Send zero or more progress events followed by exactly one success or error result and exit with code zero. Send logs to stderr.

Flush each progress line immediately. Both the fraction (0 to 1) and the message are optional. Omit the fraction for indeterminate work.

```json
{"status":"progress","progress":0.64,"message":"Uploading files…"}
```

Concurrent runs of the same profile share `paths.data`. Use the per-run `paths.temp` for intermediate files and coordinate writes to shared data. Stopping a running extension stops waiting for its result. Retrying may repeat external changes. Plupo hides Retry after a timeout.

```json
{"status":"success","items":[{"type":"text","text":"hello world.txt"}]}
```

When `output.types` includes `link`, an upload action can return a clickable web link. The title is optional. Only absolute HTTP and HTTPS links with a host are accepted.

```json
{"status":"success","items":[{"type":"link","url":"https://example.org/report","title":"Report"}]}
```

When `output.types` is empty, return `{"status":"success"}`. For all other outputs supply `items`, even when empty. Error messages may be shown to users. Never include API keys in them.

Plupo routes the same response according to the user’s preference. Clipboard mode replaces the clipboard with plain text, web links and file URLs in result order. Do not write to the clipboard yourself when returning results. Use an empty array for no results to leave the clipboard untouched. A file result is `{"type":"file","path":"/absolute/path/to/result.pdf"}`. Return existing regular files readable by Plupo. A path alone does not grant sandbox access. Invalid results reject the entire batch. Text must be nonempty. Returned cards follow normal shelf retention preferences.

To report an expected error, return this instead and exit zero. A nonzero exit reports an execution failure.

```json
{"status":"error","message":"Choose a readable PDF.","code":"INVALID_PDF","retryable":false}
```

The optional `code` appears alongside the message (1–64 ASCII letters, digits, dots, underscores or hyphens). Set `retryable` to false to hide Retry. The default is true. Plupo never retries automatically.

Each direction is limited to 100 items and 1 MiB of JSON. Plupo stops waiting after the configured timeout (30 seconds by default). This does not guarantee termination or undo file changes. Progress events count toward the output limit and do not reset the timeout.
