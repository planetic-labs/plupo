# Privacy

Choose what Plupo restores in **Preferences → General → Shelf Privacy**. The saved shelf stays on your Mac.

- **Remember file cards between launches** is on by default. Plupo saves names, bookmarks to the originals, and stack membership. Adding a regular file does not copy its contents. You can also change this setting with **Remember Shelf Between Launches** in the menu bar.
- **Also save text, web links, and images** is off by default. When enabled, the snapshot includes the actual content, including any passwords you paste and screenshots you import. Deleting the original screenshot does not remove its saved copy.
- **Delete Saved Shelf…** deletes the snapshot and turns off restoration. Current cards remain available until you quit.

If you upgrade from a version that saved text or images, Plupo keeps those copies until you choose what to do. Choose **Remove Saved Copies** to keep restoring file cards only, or **Keep Saving Content** to continue saving the other content too.

If Plupo cannot read the snapshot, it pauses saving to protect the existing data. Open **Saved Shelf Recovery…** in the menu bar to locate the snapshot or retry. For an unavailable file, use **Reconnect File…** on its card.

**Other local data.** The system clipboard is separate from the shelf snapshot. **Restore Last Removed** keeps the last removed batch in memory. File history stays in memory until you quit, with up to 50 entries and a 64 MiB limit for inline images. Each stack counts as one entry. During a session, Plupo removes temporary files once the shelf, file history, Restore Last Removed and pending actions no longer need them. Files handed to other apps get five extra minutes. Inactive sessions are eligible for cleanup at startup after 24 hours. **Preferences → General → Temporary Files** lists the largest files first. Permanently deleting a file also removes its cards, history and restore entries, and can interrupt another app reading it. Locking a temporary card keeps it on the current shelf. **Save As…** or **Keep Between Launches** makes a lasting copy. Files explicitly kept in Plupo stay in **Managed Files** even if you delete their cards or the shelf snapshot. Use **Show in Finder** to locate and delete those copies. Recent destination folders are stored as separate local bookmarks. Opening or sharing an item passes it to the selected app or service.

**Network requests.** Plupo has no analytics. Update checks go to GitHub Pages and include standard connection information such as your IP address. They contain no shelf contents or file paths. Choose **Manually** in Preferences to disable automatic checks. Opening or refreshing **Browse** fetches the signed catalog from GitHub Pages. Installing or updating an extension downloads its archive. Plupo caches the last verified catalog locally.
