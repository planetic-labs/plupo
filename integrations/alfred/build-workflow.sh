#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 /absolute/path/Add-to-Plupo.alfredworkflow" >&2
    exit 2
fi
case "$1" in
    /*.alfredworkflow) archive=$1 ;;
    *) echo "Use an absolute .alfredworkflow path." >&2; exit 2 ;;
esac
if [ -e "$archive" ] || [ -L "$archive" ]; then
    echo "The workflow archive already exists." >&2
    exit 1
fi

cd "$(dirname "$0")"
exec /usr/bin/zip -j "$archive" info.plist
