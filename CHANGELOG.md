# Changelog

## Unreleased

## 0.2.3

### Changed

- **Extensions.** Plupo stays more responsive when scripts send frequent progress updates and pinpoints invalid fields in returned items.

## 0.2.2

### Changed

- **Shelf menus.** Open, reveal, and preview items from the top of the context menu. Find image tools, matching PDF extensions, and general commands in the Actions submenu.

- **Menu bar.** Clipboard History appears below Recent Files once it has entries. Manage shelf restoration and recovery in Preferences → General → Application Data.

- **Preferences.** Navigate settings from a sidebar, choose whether to show Plupo in the menu bar or Dock, and manage saved data, temporary files, and extension folders from General.

- **Integrations.** Finder, Mail, and Print setup have their own section in Preferences. Removed the Alfred workflow installer and Raycast scripts.

### Fixed

- Text and image files offered in place keep their filenames and file actions when dropped onto the shelf.

## 0.2.1

### Added

- **Menu bar.** Bring recent files, images and stacks back to the shelf with one click. Browse thumbnails in All Files and clear the session history independently of the shelf. When disk space runs low, open temporary file management directly from the warning.
- **Temporary files.** Review temporary files by size in Preferences → General and permanently delete them to reclaim space. Plupo automatically removes unused files and allows five extra minutes for transfers.
- **Action queue.** Run up to three actions at once by default, track progress on the shelf, cancel queued work and retry failed actions. Adjust the limit in Preferences → General → Performance.
- **Quick Actions.** Enable the lightning bolt near the pointer to drop files directly onto actions. Run the same actions from the shelf’s context menu.
- **Extension profiles.** Set up multiple actions from one extension, each with its own settings, credentials and result destination.
- **Extensions (experimental).** Browse the signed catalog in Preferences, install or update actions, and pin favorites to the shelf menu. Send results to the shelf or clipboard. Plupo checks for changes to installed scripts before sharing settings and lets you retry incomplete data removal. Long-running scripts can respond to cancellation. Configure extensions with custom fields and store API keys in Keychain. An extension can offer multiple actions, ask for parameters at launch, return web links and suggest a default result destination. [Build your own extension](https://github.com/planetic-labs/plupo-extensions/blob/main/docs/extensions.md) with JSON schemas for manifests, requests and responses, per-command selection limits and timeouts, field hints and localized names and settings.
- **Choose when to check for updates.** Daily and weekly checks also run at launch. Choose **Only at launch** or **Manually** for fewer checks. Previously disabled checks stay off.
- **Install future updates automatically.** Opt in from the update window or choose **Remind Me Later** when scheduled checks are enabled.

### Changed

- **Standalone scripts and Automator workflows** no longer appear in the shelf menu. Existing files stay on disk. Custom actions now require a .plupoextension package.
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
