# Plupo — a drag-and-drop shelf for macOS

Plupo is a free, open-source menu bar app for collecting files and other content while you work. Drop items on a shelf at the edge of your screen or in a small square near your pointer. Pick them up later, organize them, create a ZIP, or share them directly.

[**Download Plupo for Mac**](https://github.com/planetic-labs/plupo/releases/latest/download/Plupo-universal.dmg) · [Release notes](https://github.com/planetic-labs/plupo/releases/latest) · [Website](https://planetic-labs.github.io/plupo/)

macOS 14 or later · Apple Silicon and Intel

![Plupo workflow showing the side shelf and the drop target near the pointer](docs/assets/plupo-workflow.webp)

*Plupo workflow illustration.*

## Three ways to use Plupo

1. **Park a file while you switch windows.** Start dragging a file in Finder, drop it on the side shelf, switch to your destination, then drag it out. Use **Toggle Shelf** in the menu bar if you need to open the shelf manually.
2. **Collect and send a ZIP.** Gather files or screenshots, select the cards with ⌘-click, then right-click a selected card and choose **Create ZIP**. Drag the new archive into a folder, or use **Share…** to send it directly.
3. **Collect downloads and screenshots automatically.** In **Preferences → Monitoring**, add directories under **Folder Monitoring** and set optional extension filters such as `pdf, png`. To collect screenshots, choose the folder where macOS saves them and enable **Add new screenshots to the shelf**.

## Features

See the [latest stable release](https://github.com/planetic-labs/plupo/releases/latest) for downloads and the [changelog](CHANGELOG.md) for changes by version.

### Show the shelf where you need it

- Place the side shelf on either screen edge and drag its header to move it up or down. Collapse a populated shelf to a slim handle and click it to reopen.
- Choose automatic, always visible, or manual opening. Automatic triggers include starting a drag, approaching the edge, or shaking the pointer mid-drag. Adjust shake sensitivity and exclude selected apps from automatic activation.
- Configure the side shelf and the square near the pointer independently, including whether to show either while holding Fn. The square can also have its own drag shortcut.
- Position the square above, below, left, or right of the pointer, or set custom X/Y offsets. A drop into the square adds the item to the side shelf.

### Add items from apps, Finder, and Terminal

- Drag files, folders, links, plain text, or images from apps that provide a supported format. Drop onto the shelf, the Plupo menu bar icon, or the area below the camera notch on supported MacBooks.
- Use **Add from Clipboard** in the menu bar or a configured global shortcut.
- In Finder, select files or folders and use **Share → Add to Plupo**. If the action is hidden, enable it under **More…** in the Share menu.
- For **Quick Actions → Add to Plupo**, choose **Install Finder Quick Action…** once in **Preferences → General → Integrations**.
- From Terminal, send files or folders to the shelf with `open -a Plupo -- "./report.pdf" "./Exports"`.

### Organize and reuse shelf items

- Collect files into expandable stacks, select multiple cards, and drag an entire stack or selection together.
- Sort by name, type, size, or arrival order. Stacks stay together and Plupo remembers the sort order.
- **Recent Files** shows the last three files, images or stacks. Choose an entry to bring it back to the shelf. **All Files → Clear All** clears file history without removing shelf items or changing Undo.
- Lock, unlock, or remove individual cards or a selection. Clear all unlocked cards at once and recover the last removed batch through **Restore Last Removed**.
- Restoring a removed card brings it back to Plupo. A file moved on disk stays at its new location.
- Choose a card size or leave cards on the shelf after dragging them out so you can reuse them.

### Work with files directly from the shelf

- Preview items with **Quick Look**, open a file with **Open With**, or reveal the original in Finder.
- Copy file paths, rename a single file in place, or copy and move files to a chosen folder. Recent folders are available from the destination menu.
- File operations distinguish entries by path and file identity. Duplicate cards for one entry stay in sync. Hard links at separate paths remain separate entries. Rename and **Move to** operate on a symbolic link itself, and dragging a symbolic link offers copy.
- Create a ZIP from selected cards, including imported screenshots. The archive appears on the shelf as a temporary ZIP. Use **Save As…** to keep a copy in a folder, or **Keep Between Launches** to save it in Plupo when shelf restoration is on.
- Use **Share…** to send a card, stack, or selection with the macOS sharing menu.

### Use the keyboard

- Configure primary and additional shortcuts for supported actions in **Preferences → Shortcuts**. This includes showing the shelf, importing from the clipboard, and opening the square during a drag.
- When the side shelf has focus, use **⌘A** to select all, **⌘C** to copy selected cards, and **⌘V** to add clipboard contents.
- While dragging files out, use **⌥** for copy or **⌘** for move where supported. Hold **⇧** at drop time to keep the cards on the shelf for that drag.
- Use ↑ and ↓ to select rows on the focused shelf. Space opens Quick Look, ← and → collapse or expand a stack, ⌘L locks or unlocks the selection, and Delete removes it.

### Automate incoming files

- Watch multiple folders with separate on/off switches and extension filters.
- Group files that arrive close together into a stack, or enable **Keep all arrivals in one stack** for a particular folder to group them across batches. The per-folder option starts off.
- Watch the macOS screenshot folder separately. Optional **Copy new screenshots to the clipboard** lets you paste the latest capture right away.

## Install and update

1. Download [Plupo-universal.dmg](https://github.com/planetic-labs/plupo/releases/latest/download/Plupo-universal.dmg).
2. To check the download’s origin before opening it, follow [Verify the DMG](#verify-the-dmg).
3. Open the DMG and drag **Plupo** into **Applications**.
4. Eject the DMG and launch Plupo from Applications.

The same DMG supports Apple Silicon and Intel. Releases include a SHA-256 checksum. Builds use an ad-hoc signature and are distributed without Apple Developer ID signing or notarization.

### Verify the DMG

For releases with a GitHub build attestation, run the command below with the GitHub CLI from the directory containing the download. Replace `vX.Y.Z` with the release tag.

```sh
gh attestation verify Plupo-universal.dmg --repo planetic-labs/plupo \
  --signer-workflow planetic-labs/plupo/.github/workflows/build.yml \
  --source-ref refs/tags/vX.Y.Z --deny-self-hosted-runners
```

The attestation verifies that the downloaded bytes came from the release workflow for that tag. Use the SHA-256 checksum to check for download corruption.

### If macOS blocks first launch

If you trust the download, try opening Plupo once, then use **System Settings → Privacy & Security → Open Anyway** and confirm. [Apple’s first-launch guidance](https://support.apple.com/102445)

If that option is unavailable and you trust the GitHub release, run this after moving Plupo to Applications:

```sh
xattr -dr com.apple.quarantine /Applications/Plupo.app
```

This only clears the quarantine flag for that copy of Plupo. Verify the download separately before opening it. No `sudo` or change to system-wide protections is needed.

### Update Plupo

Find your installed version in **Preferences → General → Updates**. Choose **Daily** (the default), **Weekly**, **Only at launch**, or **Manually**. Daily and weekly schedules also check each time Plupo starts. If you previously turned off launch checks, Plupo keeps checks manual.

Choose **Check for Updates…** at any time. When an update is available, you can install it or opt in to automatic downloads and installation of future updates. Turn automatic installation off in **Preferences → General → Updates**. With daily or weekly checks, choose **Remind Me Later** to defer a regular update. If an update is ready to install, you may see **Install on Quit** instead.

**Do I need to clear quarantine again?** Usually, no. After the first successful launch, you can normally update from within Plupo without repeating the approval steps. If you replace Plupo manually from a new DMG, macOS may ask for [first-launch approval](#if-macos-blocks-first-launch) again.

### Preview updates

Install the latest preview DMG from [GitHub Releases](https://github.com/planetic-labs/plupo/releases) if your current copy has no channel setting. Beta builds default to **Include preview updates** in **Preferences → General**, and stable builds default to stable updates only. An explicit choice persists across updates. Turning previews off does not downgrade your current installation.

### Import from Alfred, Raycast, Mail, and Print

These integrations are optional. Install Plupo in Applications and launch it once before setting them up.

| Source | Setup and use |
| --- | --- |
| Alfred | Choose **Install Alfred Workflow…** in **Preferences → General → Integrations** and confirm the import in Alfred with Powerpack. Select one or more files or folders in Alfred and choose **Add to Plupo** from Universal Actions. If you installed Plupo outside Applications, change the destination application in the workflow. |
| Raycast | Add the [Raycast scripts directory](integrations/raycast) under **Raycast Settings → Extensions → Script Commands → Add Directories**. Run **Add Finder Selection to Plupo** after selecting files in Finder. Allow Finder automation if macOS asks. For **Add Clipboard to Plupo**, create a shortcut named **Plupo Clipboard Import** containing Plupo’s **Add Clipboard to Plupo** action. |
| Mail | Choose **Install Mail Attachments Quick Action…** in **Preferences → General → Integrations** and confirm installation. In Mail, select one or more messages and choose **Mail → Services → Add Mail Attachments to Plupo**. Automator saves the attachments to Downloads and passes those files to Plupo. |
| Print | Choose **Add Plupo to the PDF Menu…** in **Preferences → General → Integrations** and confirm the **PDF Services** folder. If it is missing, create it inside **Library** when prompted. Reopen the Print dialog and choose **PDF → Add PDF to Plupo**. Use **Save As…** or drag the resulting temporary PDF to a folder to keep a permanent copy. To remove the menu entry, delete the link in `~/Library/PDF Services`. |

### Quick Actions

Enable **Show Quick Actions** in **Preferences → Shelf** and choose a trigger for the pointer shelf. While dragging, hover over the lightning bolt for a quarter of a second. Drop onto a tile to run it directly or onto the square to park the items. The strip opens above the square near the bottom edge. Right-click a card, stack or selection to use **Quick Actions** with items already on the shelf.

Create a ZIP, copy file paths, make a PDF from images or run an enabled extension. Plupo checks the entire selection before running the action. If only some items load, the action does not run.

The shelf shows a temporary card for each action. Up to three actions run at once by default. Change the limit (1–8) in **Preferences → General → Performance**. Additional actions wait in submission order. You can still add items to the shelf.

Cards show progress when available. Cancel a queued action or retry a failed one from its card. For running extensions, stopping only stops Plupo from waiting. The script may continue, so check for changes before retrying.

### Extensions

Open **Preferences → Extensions → Browse** to explore the [official catalog](https://github.com/planetic-labs/plupo-extensions). Try **Copy File Names** to copy names to the clipboard or **Create Path List** to put paths on the shelf.

1. Click **Install** and confirm the Application Scripts folder the first time. Plupo saves a local access bookmark after a successful installation and reuses it for installs, updates and removal. If access expires, confirm the folder again. If macOS blocks the copy, copy the package in Finder and select the copy with **Install Extension…**. To install a local package, choose **Install Extension…** and select its entire `.plupoextension` folder.
2. Enable the extension under **Installed**. Use the gear to change its name, icon, input filter or results. Extensions can offer multiple commands with individual pins and result destinations. They can also ask for one-time parameters before each run. Plupo stores password fields in macOS Keychain. The script receives their values when it runs, so share API keys only with trusted extensions. Click the pin to move a command directly into the context menu.
3. Right-click a card or stack and choose **Extensions** (or **Quick Actions** when enabled). Only actions matching the entire selection appear.
4. **Browse** offers newer versions. Updates replace local edits to the package. Updating or disabling an extension preserves its settings. The trash button under **Installed** moves the package to the Trash and clears its settings. Reinstalling starts with the defaults.

Use **+** beside an installed extension to add a named profile. For example, configure two destinations for the same upload script. Each profile is a separate action with its own fields, secrets, icon, filter and result destination. Deleting a profile leaves the package and other profiles in place. Removing the package removes all its actions.

**Only install extensions you trust.** Plupo checks the catalog signature and package checksum. This verifies origin and integrity, not script behavior. Extensions run outside the app sandbox and can modify originals. Returned cards follow your usual privacy settings. Python or Ruby actions require the corresponding interpreter. Standalone scripts and Automator workflows are no longer listed. Existing files stay on disk.

If an extension needs a newer Plupo version, Preferences shows the requirement. If the extension has saved data, removal also moves it to the Trash by default. Uncheck **Also delete extension data** to keep it for a future reinstall.

Validate a local package with `scripts/test-extension.sh MyAction.plupoextension`. Add `--run README.md` to run a trusted file action without installing it.

[Build your own extension](docs/extensions.md) · [Submit an extension](https://github.com/planetic-labs/plupo-extensions/blob/main/CONTRIBUTING.md)

## Privacy

Choose what Plupo restores in **Preferences → General → Shelf Privacy**. The saved shelf stays on your Mac.

- **Remember file cards between launches** is on by default. Plupo saves names, bookmarks to the originals, and stack membership. Adding a regular file does not copy its contents. You can also change this setting with **Remember Shelf Between Launches** in the menu bar.
- **Also save text, web links, and images** is off by default. When enabled, the snapshot includes the actual content, including any passwords you paste and screenshots you import. Deleting the original screenshot does not remove its saved copy.
- **Delete Saved Shelf…** deletes the snapshot and turns off restoration. Current cards remain available until you quit.

If you upgrade from a version that saved text or images, Plupo keeps those copies until you choose what to do. Choose **Remove Saved Copies** to keep restoring file cards only, or **Keep Saving Content** to continue saving the other content too.

If Plupo cannot read the snapshot, it pauses saving to protect the existing data. Open **Saved Shelf Recovery…** in the menu bar to locate the snapshot or retry. For an unavailable file, use **Reconnect File…** on its card.

**Other local data.** The system clipboard is separate from the shelf snapshot. **Restore Last Removed** keeps the last removed batch in memory. File history stays in memory until you quit, with up to 50 entries and a 64 MiB limit for inline images. Each stack counts as one entry. During a session, Plupo removes temporary files once the shelf, file history, Restore Last Removed and pending actions no longer need them. Files handed to other apps get five extra minutes. Inactive sessions are eligible for cleanup at startup after 24 hours. **Preferences → General → Temporary Files** lists the largest files first. Permanently deleting a file also removes its cards, history and restore entries, and can interrupt another app reading it. Locking a temporary card keeps it on the current shelf. **Save As…** or **Keep Between Launches** makes a lasting copy. Files explicitly kept in Plupo stay in **Managed Files** even if you delete their cards or the shelf snapshot. Use **Show in Finder** to locate and delete those copies. Recent destination folders are stored as separate local bookmarks. Opening or sharing an item passes it to the selected app or service.

**Network requests.** Plupo has no analytics. Update checks go to GitHub Pages and include standard connection information such as your IP address. They contain no shelf contents or file paths. Choose **Manually** in Preferences to disable automatic checks. Opening or refreshing **Browse** fetches the signed catalog from GitHub Pages. Installing or updating an extension downloads its archive. Plupo caches the last verified catalog locally.

## Build from source

Plupo uses SwiftUI and AppKit and has no third-party app dependencies. Use Xcode with the macOS SDK and command-line tools selected.

```sh
git clone https://github.com/planetic-labs/plupo.git
cd plupo
```

Open `Plupo.xcodeproj`, select the **Plupo** scheme and your Mac, then choose **Product → Run**. If signing is required, select your development team under **Signing & Capabilities**. A build with a different bundle identifier has its own preferences.

To build without signing:

```sh
xcodebuild -project Plupo.xcodeproj -scheme Plupo \
  -configuration Debug -destination 'generic/platform=macOS' \
  -derivedDataPath build ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build
```

The app is built at `build/Build/Products/Debug/Plupo.app`. See [Releasing Plupo](docs/RELEASING.md) for DMG packaging, changelog previews and publication. Run `bash Tests/run.sh` for all Swift checks, or pass `--headless` for the model and update checks. Run `bash Tests/run.sh --window` in a macOS desktop session for the window and menu checks. Drag-and-drop compatibility depends on the source and destination apps, so include both when reporting a problem.

## Contributing translations

English is the source language and the only language currently available. To contribute a translation, add your language in Xcode and translate the String Catalogs for both targets.

- **Plupo** — [Interface](Plupo/Localizable.xcstrings) and [app metadata](Plupo/InfoPlist.xcstrings)
- **Share extension** — [Interface](PlupoShare/Localizable.xcstrings) and [extension metadata](PlupoShare/InfoPlist.xcstrings)

Keep keys such as `import.files.partialSuccess` unchanged. Translate the values, preserve numbered placeholders such as `%1$lld` and `%2$lld`, and provide the plural forms your language needs. Check the shelf, preferences, menus, and Share extension in the new language before submitting a pull request.

## Contributing

[Open an issue](https://github.com/planetic-labs/plupo/issues) for a bug report or feature suggestion. For drag-and-drop issues, include your macOS version, the apps involved, and the steps to reproduce it. Please discuss larger changes before opening a pull request.

Plupo is an independent alternative to tools such as Yoink and Dropover and is released under the [MIT License](LICENSE).
