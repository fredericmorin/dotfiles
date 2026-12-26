#!/bin/sh
set -e
cd "$(dirname "$0")"
swiftc -O -target arm64-apple-macos14.4 ./*.swift -o in.fmor.deck.sdPlugin/deck
npx --yes @elgato/cli@latest pack in.fmor.deck.sdPlugin --force
