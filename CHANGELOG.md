# Changelog

## Unreleased

### Added

- **Choose when to check for updates.** Daily and weekly checks also run at launch. Choose **Only at launch** or **Manually** for fewer checks. Previously disabled checks stay off.
- **Install future updates automatically.** Opt in from the update window or choose **Remind Me Later** when scheduled checks are enabled.

### Changed

- **General** opens first in Preferences. Set up Finder, Mail, Alfred, and the Print dialog’s PDF menu under **General → Integrations**.

## 0.2.0

### Added

- **See your installed version** in **Preferences → General → Updates** without checking for updates.

- **Localization support.** Contributors can now translate Plupo and its Share extension. English is currently the only available language.

- **Try preview updates.** Choose **Preferences → General → Include preview updates** to receive beta builds alongside stable releases. Turn it off to wait for the next stable release.

### Changed

- **Update directly in Plupo.** Plupo keeps your existing preference for automatic checks at launch. Review what’s new and choose **Install Update** to download and install the new version. You usually won’t need to clear quarantine again.

### Fixed

- **See the installed beta number.** The update window now shows the beta suffix (for example, **0.2.0b2**) when checking for updates.

## 0.1.14

### Added

- **Restore removed items from the keyboard.** Hold F5 for about a second and release it to restore the last removed batch, or assign a different shortcut in Preferences.

- **See when an original is in the Trash.** Plupo marks its card and offers **Move Originals to Trash…** for selected file cards.
- **Recall clipboard entries.** Enable local, session-only clipboard history to copy or pin recent entries and exclude apps. Common password managers are excluded by default.
- **Send files from Shortcuts.** Add **Add Files to Plupo** after an action that supplies files.
- **Adjust folder import delay.** Choose how long a watched folder waits before adding a batch to the shelf.
- **Collect email and color on the shelf.** Import supported Mail message files and copy recognized colors as HEX, RGB, or HSL.
- **Run user actions on a selection.** Send shelf items to executable shell scripts or Automator workflows from the card or stack menu.
- **Process images from the shelf.** Resize, convert, compress, remove metadata, combine images, or create a PDF from the Image Actions menu. Results appear as new cards.
- **Expand the shelf for a closer look.** Open a wider view to read long filenames and review more items, then return to the compact shelf.
- **Send files from Alfred.** Install the workflow from the Plupo menu bar to add files and folders from Alfred’s Universal Actions.
- **Import from Raycast.** Run commands to add selected Finder files or clipboard contents to the shelf.
- **Collect Mail attachments.** Install a Quick Action to send attachments from selected messages to the shelf.
- **Send a PDF from the print dialog.** Set up the PDF menu action from the Plupo menu bar to add a printable document to the shelf.
- **Try experimental features from Preferences.** Enable the section to try one-click updates in builds configured for the experiment.

### Changed

- **Keep the shelf width steady.** The empty shelf opens at the standard width and keeps it when you add files.

## 0.1.13

### Added

- **Use the shelf with the keyboard and VoiceOver.** Navigate cards and stacks, preview items, and lock or remove the selection.

- **Verify the DMG’s origin.** GitHub release downloads include a build attestation that can be checked with the GitHub CLI.

### Fixed

- **Check updates for your Mac.** Plupo offers a compatible DMG and opens the notes for the exact release.
- **Catch replacements in watched folders.** A new file at the same path can be imported, and automatic screenshot copying chooses the newest capture in the batch.
- **Flag incomplete transfers.** Plupo reports which part of a drag, copy or share could not be prepared.

- **Avoid conflicting menu shortcuts.** Preferences reports when a key combination is already assigned to a menu command.

- **Keep the shelf responsive during file activity.** Shelf saves and folder scans run in the background. Copying and moving files shows progress and lets you cancel the remaining files.

- **Manage file access when moving files.** Plupo can ask for folder access again and lets you forget recent destinations in Shelf Privacy.

- **Save temporary files before they expire.** Imported copies and created ZIPs are marked as temporary and can be saved to a folder or kept between launches.

- **Keep imports responsive.** Slow providers time out, large imports are limited, and usable items stay in their original order.

- **Review links before opening another app.** Plupo confirms non-web links, shares them as text, and rejects remote file URLs on import.

- **Use the correct image extension.** Exported images are named for their actual format, even if the source suggests a different extension.

- **Keep duplicate file cards in sync.** Renaming or moving an original updates its other cards, and Plupo checks that the original still matches before changing it.

- **Keep track of moved files.** If the destination cannot be resolved after a drag, Plupo keeps the card and offers **Reconnect File…**.

- **Keep folder stacks intact when restoring cards.** Restore Last Removed keeps new arrivals in the same stack and respects stacks you’ve split.
- **Protect the saved shelf.** Preserve unreadable snapshots, reconnect temporarily unavailable files, and surface saving errors.
- **Control what the shelf saves.** File cards can still be restored while text, web links, images, and screenshots stay session-only by default. Review saved copies from earlier versions in **Shelf Privacy**.

## 0.1.11

### Added

- **File actions from the shelf.** Reveal selected files in Finder, copy their paths, or copy and move them to a chosen or recent folder.
- **Keyboard controls on the shelf.** Use ⌘A to select all cards, ⌘C to copy the selection, and ⌘V to add clipboard contents.
- **Monitor multiple folders.** Give each folder its own extension filter and keep a separate screenshot folder.
- **Add files from Finder Quick Actions.** Install **Add to Plupo** from the menu bar to send selected files and folders straight to the shelf.
- **Open files with another app.** Choose a compatible app from the file’s **Open With** menu.
- **Sort the shelf.** Order cards by name, type, size, or when they were added. Stacks stay together.
- **Keep items for one drag.** Hold ⇧ as you drop items into another app to keep their cards on the shelf.
- **Manage selected cards together.** Lock, unlock, or remove multiple selected cards from the shelf.
- **Create ZIP archives.** Pack shelf items, including screenshots, into a ZIP and drag the resulting archive to its destination.
- **Share from the shelf.** Send a card, stack, or selection with the macOS sharing menu.
- **Collapse the shelf to an edge handle.** Minimize a populated shelf to a slim handle and click it to reopen your cards.
- **Rename a file from the shelf.** Use **Rename…** to change the original filename in place.
- **Group monitored arrivals.** Files that arrive close together form a stack. Enable **Keep all arrivals in one stack** for a watched folder to keep adding to its stack across batches.
- **Copy new screenshots automatically.** Enable clipboard copying in **Preferences → Monitoring**.

## 0.1.10

### Added

- **Drop near your pointer.** Catch a file in a small square, then pick it up from the side shelf. Choose how each shelf opens and place the square with a preset or your own X/Y offsets.

### Changed

- **Move the side shelf.** Drag its header to place it anywhere along the screen edge. Plupo remembers the position. You can also turn off activation near the edge.
- **Set two shortcuts per action.** Click a binding in the redesigned Shortcuts tab to record a primary or additional shortcut for supported actions.
- **Updated quick-start guide.** The README illustrates both ways to drop files.

### Fixed

- **Hold Fn to show the shelf.** Arrow keys no longer trigger this shortcut.
