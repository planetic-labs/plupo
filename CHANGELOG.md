# Changelog

## Unreleased

### Fixed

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
