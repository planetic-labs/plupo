# Plupo — A Free, Open-Source Yoink Alternative for macOS

*Drag. Drop. Keep moving.*

Plupo is a free, open-source drag-and-drop shelf for macOS. Park files on the side shelf or drop them into a small square near your pointer. Then switch to another window or app and drag the files out from the side shelf.

[**Download for Mac ↓**](https://github.com/planetic-labs/plupo/releases/latest/download/Plupo-universal.dmg) · [Release notes](https://github.com/planetic-labs/plupo/releases/latest) · [Website](https://planetic-labs.github.io/plupo/)

Apple Silicon & Intel · macOS 14.0 or later · Free and open source

<p align="center">
  <img src="docs/assets/plupo-workflow.webp" alt="Drag a file from Downloads to the side shelf, then into your project folder. You can also drop a file onto the square near the pointer and pick it up from the side shelf." width="1200">
  <br>
  <sub>Illustrated workflow, not a screenshot. Park a file, switch windows, and drag it where it belongs.</sub>
</p>

## Overview

Plupo lives in the menu bar. File cards reference their original locations. In **Preferences → General → Shelf Privacy**, choose whether to restore file cards and whether to save text, web links, images, and screenshots between launches.

## Features

- **Two drop targets.** Set when the side shelf and the square near your pointer appear. Drag the side shelf by its header to move it, or adjust the square’s position with presets and X/Y offsets.
- **Customizable shortcuts.** Set primary and additional bindings for showing the shelf, adding clipboard contents, and calling up the square during a drag.
- **Automatic imports.** Watch Downloads and other folders for new files, set extension filters per folder, and choose a separate folder for macOS screenshots.
- **Batch dragging.** Drop multiple files at once, select several cards, and drag them out together. Plupo also accepts links, text, and images when the source app provides a supported format.
- **Reusable items.** Lock items to keep them handy, or enable **Keep items on shelf after dragging them out** for the whole shelf.

File actions, shelf keyboard controls, and multiple monitored folders are available in the current source and will ship in a release after v0.1.10.

Compatibility depends on the representations supplied by the source app and accepted by the destination. Interactive testing across applications and displays is still needed.

## Requirements

- **macOS 14.0 or later**, as configured in the Xcode project.
- **Apple Silicon or Intel Mac**. The universal app includes both architectures.

One universal DMG runs natively on Apple Silicon (`arm64`) and Intel (`x86_64`). Intel and macOS 14 runtime behavior still needs testing on those systems.

The app uses macOS drag-and-drop integration and sandboxed access to user-selected files and destinations. There is no explicit Accessibility or Input Monitoring permission request in the current source; cross-application drag detection has not been verified interactively.

## Installation

[**Download Plupo for Apple Silicon and Intel**](https://github.com/planetic-labs/plupo/releases/latest)

1. Download `Plupo-universal.dmg` from the latest release.
2. Open the DMG and drag **Plupo** into **Applications**.
3. Eject the DMG and open Plupo from Applications.

These early preview builds use an ad-hoc signature, without an Apple Developer ID certificate or Apple notarization. macOS may block the first launch. If you trust the download, try opening Plupo once, then choose **System Settings → Privacy & Security → Open Anyway** and confirm. See [Apple's first-launch guidance](https://support.apple.com/102445). Do not disable system-wide security protections.

If the standard **Open Anyway** route does not work and you trust the release downloaded from this repository, you can remove the download quarantine flag from the installed Plupo app only:

```sh
xattr -dr com.apple.quarantine /Applications/Plupo.app
```

This removes the quarantine flag; it does not sign, notarize, or verify the app. No `sudo` or system-wide Gatekeeper change is needed. Run it only after installing Plupo in Applications; a newly downloaded update may need approval again.

Release downloads include a SHA-256 checksum. The app is built on GitHub for Apple Silicon and Intel without an Apple account or personal signing certificate. You can also build from source below.

## Updates

Use **Check for Updates…** in the menu bar or Preferences to find a newer release. Automatic checks are enabled by default and can be disabled in Preferences. When a new version is available, choose **Download Update** to download the DMG or **View Release Notes** to see what changed. Open the DMG and replace Plupo in Applications. Older versions without this feature need to be updated manually once.

## Build from Source

You need a Mac and Xcode with its macOS SDK and command-line tools selected. The project records Xcode 26.3 as its creation version and uses Swift 5 language mode. Compatibility with older Xcode versions has not been verified. There are no third-party package dependencies; the interface uses SwiftUI and AppKit.

1. Clone this repository:

   ```sh
   git clone https://github.com/planetic-labs/open-drag-shelf.git
   cd open-drag-shelf
   ```

2. Open `Plupo.xcodeproj` in Xcode.
3. Select the **Plupo** scheme and your Mac as the run destination.
4. Choose **Product → Run**. If signing is required, select your development team in **Signing & Capabilities**. For a personal signed build, use your own unique bundle identifier.

To attempt a local Debug build without signing:

```sh
xcodebuild -project Plupo.xcodeproj -scheme Plupo \
  -configuration Debug -destination 'generic/platform=macOS' \
  -derivedDataPath build ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build
```

The expected output is `build/Build/Products/Debug/Plupo.app`.

Universal Release builds target both Apple Silicon and Intel with a minimum of macOS 14.0. Compilation does not replace runtime testing on Intel or macOS 14.

## Usage

1. Launch Plupo, then start dragging a file from Finder.
2. Drop it onto the shelf. Use **Toggle Shelf** in the menu bar if needed.
3. Switch to the destination application or folder.
4. Drag the item from Plupo to its destination.

Use the item's lock button or enable **Keep items on shelf after dragging them out** in preferences when you need to reuse an item. The trash button clears unlocked items; an item's remove button removes it individually.

With the side shelf focused, use **⌘A** to select all cards, **⌘C** to copy the selection, or **⌘V** to add items from the clipboard. Right-click a file, stack, or selected card to reveal files in Finder, copy their paths, or send them to a chosen or recent folder.

### Configure the shelf near your pointer

In **Preferences → Shelf → Shelf Near Pointer**, choose when the square should appear. Its triggers are off by default. The side shelf has its own settings in **Side Shelf**. In **Preferences → Shortcuts**, assign **Show near pointer during drag** to call up the square with a key.

Choose **Above**, **Below**, **Left**, or **Right** to fill in the offset fields, or enter your own values in points. For example, **X = −100, Y = 100** puts the center of the square 100 points left and 100 points below the pointer. Drop a file into the square to add it to the side shelf.

### Add downloads and screenshots automatically

In **Preferences → Monitoring**, use **Add Folder…** under **Folder Monitoring**. Each folder has its own switch and an optional list of file extensions, such as `pdf, png`. Under **Screenshots**, choose the folder where macOS saves your screenshots and enable **Add new screenshots to the shelf**.

### Add files from the Share menu

Select one or more files in Finder and choose **Share → Add to Plupo**. Plupo adds the files to the shelf as soon as you choose the action. If the action is hidden, enable it under **More…** in the Share menu.

### Add files with a Finder Quick Action

Choose **Install Finder Quick Action…** in Plupo’s menu bar and confirm the installation. Then select one or more files or folders in Finder, right-click, and choose **Quick Actions → Add to Plupo**. If it is hidden, use **Quick Actions → Customize…** to enable it.

### Add files from Terminal

Use macOS’s `open` command to add files or folders to the shelf:

```bash
open -a Plupo -- "./report.pdf" "./Exports"
```

Plupo opens the shelf with the items. If you have multiple builds installed, use the path to the app in place of `Plupo`.

## Why Plupo?

Plupo aims to be a small, thoughtfully crafted native Mac utility: simple interactions, minimal interruptions, and a focused native Mac experience. It is free and open source under the MIT license.

Plupo is independently developed as an alternative to utilities such as Yoink and Dropover. It is not affiliated with, sponsored by, or endorsed by their developers.

## Project Status

Plupo is in early development. Features and behavior may change. It has not been validated for everyday use.

Current behavior and limitations:

- Items are removed only after a destination accepts the drag. Cancelled or rejected drags keep the item; locked items and the keep-items preference preserve it.
- Quick Look previews files, text, and images in a dedicated window. A link preview opens the browser only when you click **Open Link**.
- Launch at login uses macOS Service Management. Registration and first-launch approval still need manual verification with an installed build, particularly for the ad-hoc-signed downloads.
- **Manual (Menu Bar)** mode lets you toggle the shelf from the menu bar or with an optional global shortcut. New installations use **F5** by default. Change or disable it under **Preferences → Shortcuts → Toggle Shelf Shortcut**.
- File size and thumbnail metadata are captured when an item is added and are not continuously refreshed.

The current code passes 26 import, drag, and export regression checks plus 9 window and menu checks. These do not replace interactive testing across applications.

## Privacy

**Saved shelf.** Under **Preferences → General → Shelf Privacy**, file cards can be restored using locally saved names and bookmarks. File contents stay at their original locations. Saving text, web links, and images is off by default. When enabled, Plupo stores the actual text and image bytes, including screenshots imported from a watched folder, in its private local shelf snapshot. Deleting the original screenshot leaves that saved copy on the shelf. On upgrade, earlier saved copies are kept until you review the choice. Use **Remove Saved Copies** to remove that content from the snapshot or **Delete Saved Shelf…** to clear the whole snapshot and turn off restoration.

**Other local data.** Copy actions and optional automatic screenshot copying write to the system clipboard. Plupo does not clear it when you quit or delete the snapshot. **Restore Last Removed** keeps the last removed batch in memory. Temporary exports and ZIP archives can remain on disk until normal exit or the next launch. The recent **Copy To** and **Move To** folders are saved as separate local bookmarks. Opening or sharing an item passes it to the selected app or service.

**Update checks.** Plupo checks GitHub for releases at launch and when you choose **Check for Updates…**. You can turn off checks at launch in Preferences. GitHub receives standard connection information such as your IP address. Update requests contain no shelf contents or file paths. Plupo has no analytics.

Changing the bundle identifier does not migrate preferences from the previous identifier.

## Contributing

Bug reports, feature suggestions, pull requests, and general feedback are welcome. [Open an issue](https://github.com/planetic-labs/open-drag-shelf/issues) with your macOS version, steps to reproduce, and the source and destination apps involved. Please discuss larger changes before starting a pull request.

## License

Plupo is released under the [MIT License](LICENSE).
