# Contributing to Plupo

## Build from source

Plupo uses SwiftUI and AppKit. Use Xcode with the macOS SDK and command-line tools selected.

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

## Report a bug or suggest a feature

[Open an issue](https://github.com/planetic-labs/plupo/issues) for a bug report or feature suggestion. For drag-and-drop issues, include your macOS version, the apps involved, and the steps to reproduce it. Please discuss larger changes before opening a pull request.
