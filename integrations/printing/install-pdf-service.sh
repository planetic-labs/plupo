#!/bin/sh
set -eu

app=${1:-/Applications/Plupo.app}
if [ ! -f "$app/Contents/Info.plist" ] ||
   [ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")" != org.plupo.Plupo ]; then
    echo "Pass the path to your installed Plupo.app." >&2
    exit 1
fi
app=$(cd "$app" && pwd -P)
services="$HOME/Library/PDF Services"
mkdir -p "$services"
destination="$services/Add PDF to Plupo"
if [ -e "$destination" ] || [ -L "$destination" ]; then
    echo "A PDF service already exists at $destination." >&2
    exit 1
fi
ln -sh "$app" "$destination"
